"""Read-only check of the ALA1 eMMC workflow artifact. Python 3.8+, no packages."""
import argparse
import gzip
import hashlib
import struct
import sys
import uuid
import zipfile
import zlib

M = 1024 * 1024
SIZE = 1024 * M
LAST = SIZE // 512 - 1
IMAGE = "istoreos-25.12-linkfog-ala1-emmc-gpt-squashfs-v9-overlay2g.img.gz"
UBOOT = "82ff36c1d31f3ee46191ef20e4a13221aa1b6cf0ad02b19ea2f4103a7966ab6f"
PARTS = [("BOOT", 32, 128), ("rootfs", 160, 512), ("rootfs_data", 672, 351)]


def require(ok, message):
    if not ok:
        raise ValueError(message)


def gpt(header, entries, primary):
    require(header[:8] == b"EFI PART", "Missing GPT signature")
    require(struct.unpack_from("<II", header, 8) == (65536, 92), "GPT revision or size")
    test = bytearray(header[:92])
    test[16:20] = bytes(4)
    require(zlib.crc32(test) == struct.unpack_from("<I", header, 16)[0], "GPT header CRC")
    at, other, table = (1, LAST, 2) if primary else (LAST, 1, LAST - 32)
    require(struct.unpack_from("<4Q", header, 24) == (at, other, 34, LAST - 33), "GPT LBAs")
    require(struct.unpack_from("<QIII", header, 72) == (table, 128, 128, zlib.crc32(entries)),
            "GPT entries or CRC")
    disk = uuid.UUID(bytes_le=header[56:72])
    require(disk.int % 256 == 0, "Unexpected disk ID")
    for n, (name, start, length) in enumerate(PARTS):
        part = entries[n * 128:(n + 1) * 128]
        require(part[56:].decode("utf-16le").rstrip("\0") == name, "GPT label " + name)
        require(uuid.UUID(bytes_le=part[16:32]).int == disk.int + n + 1, "PARTUUID " + name)
        require(struct.unpack_from("<QQ", part, 32) == (start * 2048, (start + length) * 2048 - 1),
                "Partition range " + name)
    require(not any(entries[3 * 128:]), "Unexpected additional partition")
    return disk


LOADER_SIZE=9563064

def check_fit(loader):
    def need(ok, msg):
        if not ok:
            raise ValueError("ALA1 FIT: "+msg)
    def word(blob, pos):
        return struct.unpack_from(">I",blob,pos)[0]
    start=0x800000-0x8000
    f=loader[start:]
    need(loader[:4]==b"RKNS" and f[:4]==bytes.fromhex("d00dfeed"),"bad RKNS/FIT header")
    size,cur,strings=struct.unpack_from(">III",f,4)
    need(cur<strings<size<=len(f) and size%4==0,"metadata bounds")
    nodes={}
    stack=[]
    while cur<strings:
        tag=word(f,cur)
        cur+=4
        if tag==1:
            end=f.index(b'\x00',cur,strings)
            stack.append(f[cur:end].decode("ascii"))
            nodes["/".join(stack)]={}
            cur=(end+4)&~3
        elif tag==2:
            need(bool(stack),"unbalanced FIT nodes")
            stack.pop()
        elif tag==3:
            n,key=struct.unpack_from(">II",f,cur)
            cur+=8
            need(cur+n<=strings and strings+key<size and stack,"property bounds")
            k=strings+key
            name=f[k:f.index(b'\x00',k,size)].decode("ascii")
            nodes["/".join(stack)][name]=f[cur:cur+n]
            cur=(cur+n+3)&~3
        elif tag==4:
            continue
        elif tag==9:
            break
        else:
            raise ValueError("Bad FIT tag")
    need(tag==9 and not stack,"incomplete FIT")
    expected={"u-boot","fdt-1"}|{"atf-"+str(i) for i in range(1,7)}
    need({p[8:] for p in nodes if p.startswith('/images/') and p.count('/')==2}==expected,"unexpected image list")
    last=size
    for name in sorted(expected,key=lambda name:word(nodes['/images/'+name]['data-offset'],0)):
        path="/images/"+name
        node=nodes[path]
        off=size+word(node["data-offset"],0)
        n=word(node["data-size"],0)
        need(n>0 and last<=off and off+n<=len(f),name+" truncated or overlapping, expected end at disk offset "+hex(0x800000+off+n))
        data=f[off:off+n]
        h=nodes[path+"/hash"]
        need(h["algo"]==b"sha256\x00" and hashlib.sha256(data).digest()==h["value"],name+" SHA-256 mismatch")
        if name=="fdt-1":
            need(data[:4]==bytes.fromhex("d00dfeed") and word(data,4)==n and b'linkfog,ala1\x00' in data,"wrong board DTB")
        print("FIT OK",name,n,hashlib.sha256(data).hexdigest())
        last=off+n
    need(last==len(f) and len(loader)==LOADER_SIZE and hashlib.sha256(loader).hexdigest()==UBOOT,"full loader length or digest")


def inspect(stream):
    def take(offset, length):
        require(stream.tell() <= offset, "Invalid read order")
        while stream.tell() < offset:
            require(stream.read(min(M, offset - stream.tell())), "Truncated image")
        data = stream.read(length)
        require(len(data) == length, "Truncated image")
        return data

    mbr = take(0, 512)
    require(struct.unpack_from("<II", mbr, 454) == (1, LAST), "protective MBR size")
    require(mbr[510:] == b"\x55\xaa" and mbr[450] == 238, "Protected MBR")
    header = take(512, 512)
    entries = take(1024, 16384)
    disk = gpt(header, entries, True)
    check_fit(take(32768, LOADER_SIZE))
    require(take(32 * M + 1080, 2) == b"\x53\xef", "BOOT ext4 magic")
    root = take(160 * M, 96)
    require(root[:4] == b"hsqs" and 96 < struct.unpack_from("<Q", root, 40)[0] <= 512 * M,
            "SquashFS header")
    require(take(672 * M, 9) == b"RESET000\n", "rootfs_data marker")
    backup = take(SIZE - 33 * 512, 16384)
    require(backup == entries and gpt(take(SIZE - 512, 512), backup, False) == disk,
            "Mismatched backup GPT")
    require(not stream.read(1), "Unexpected trailing data")
    return disk


def verify(path):
    with zipfile.ZipFile(path) as archive:
        for name in (IMAGE, "SHA256SUMS"):
            require(archive.namelist().count(name) == 1, "Expected one " + name)
        require(archive.getinfo("SHA256SUMS").file_size < 4096, "Unexpected checksum file size")
        require(0 < archive.getinfo(IMAGE).file_size <= SIZE, "Unexpected compressed size")
        digest = hashlib.sha256()
        with archive.open(IMAGE) as src:
            for chunk in iter(lambda: src.read(M), b""):
                digest.update(chunk)
        require(archive.read("SHA256SUMS").decode("ascii").split() == [digest.hexdigest(), IMAGE],
                "SHA256SUMS mismatch")
        print("Image SHA-256", digest.hexdigest(), flush=True)
        with archive.open(IMAGE) as src, gzip.GzipFile(fileobj=src) as stream:
            print("GPT disk", inspect(stream))
        print("ALA1 eMMC: 1 GiB seed, 351 MiB rootfs_data. First boot sets p3 to 2 GiB and leaves the rest unallocated.")
        print("PASS: gzip, GPT, U-Boot, partition offsets, filesystem signatures and reset marker.")
        print("This is not a hardware boot test. Check the ZIP digest against GitHub separately.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("artifact", help="Path to ala1-emmc-N-N.zip")
    try:
        verify(parser.parse_args().artifact)
    except (OSError, ValueError, EOFError, zipfile.BadZipFile, zlib.error, struct.error) as exc:
        sys.exit("FAIL: " + str(exc))
