"""Publish only verified ALA1 artifacts from a trusted completed Actions run."""
from pathlib import Path
import gzip, hashlib, json, os, re, runpy, shutil, struct, subprocess, sys, tempfile, zipfile, zlib

REPO = "Git-568996/istoreos"
BRANCH = "linkfog-ala1"
BASE = "9c7121d68a7bf158ffde129a8c9b7247e3d1d574"
DIR = Path(__file__).resolve().parent
checker = runpy.run_path(str(DIR / "verify-ala1.py"))
image = checker["IMAGE"]
workflows = [".github/workflows/build-linkfog-ala1-emmc.yml", ".github/workflows/build-linkfog-ala1.yml"]
def check(cond, msg):
    if not cond:
        raise SystemExit("Refusing release: " + msg)

def gh(*args):
    return subprocess.check_output(["gh", *args], text=True).strip()

def api(path):
    return json.loads(gh("api", "repos/" + REPO + "/" + path))

def ancestor(a, b):
    return api(f"compare/{a}...{b}?per_page=1")["merge_base_commit"]["sha"] == a

def digest(path):
    with path.open("rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest()

def validate(arc, dest, head, monitor):
    checker["verify"](arc)
    with zipfile.ZipFile(arc) as z:
        def extract(name, limit=131072):
            check(z.namelist().count(name) == 1 and 0 < z.getinfo(name).file_size <= limit, name)
            out = dest / Path(name).name
            with z.open(name) as src, out.open("xb") as dst:
                shutil.copyfileobj(src, dst)
            return out
        for name in ("source.txt", "upstream-release.txt", "ala1-apps.txt", "packages.manifest",
                     "SHA256SUMS", "SHA256SUMS-raw.txt", "ota/metadata.json", "ota/SHA256SUMS-ota",
                     "ota/version.latest.v2", "ota/version.index.v2"):
            extract(name)
        def read(name):
            return (dest / name).read_text(encoding="utf-8").strip()
        marker = read("upstream-release.txt")
        check(re.fullmatch(r"[0-9]{10}", marker), "upstream marker")
        ident = read("version.index.v2")
        check(re.fullmatch(r"[0-9]{14}", ident), "build ID")
        ota = f"ala1-{ident}-sysupgrade.img.gz"
        factory = extract(image, 512 << 20)
        update = extract("ota/" + ota, 512 << 20)
    meta = json.loads(read("metadata.json"))
    revision = meta["version"]["revision"]
    check(re.fullmatch("[a-f0-9]{40}", revision) and (monitor or revision == head), "candidate")
    check(read("source.txt").splitlines()[0] == "base=" + head and
          read("source.txt").splitlines()[2] == "candidate=" + revision, "source binding")
    check(meta["supported_devices"] == ["linkfog,ala1"] and meta["ala1_build"] == ident and
          meta["ala1_layout"] == "gpt-v1" and meta["version"]["target"] == "rockchip/armv8" and
          meta["version"]["board"] == "linkfog_ala1" and meta["compat_version"] == "1.0", "board metadata")
    apps = set(read("ala1-apps.txt").splitlines())
    packages = {line.split()[0] for line in read("packages.manifest").splitlines() if line.strip()}
    check(len(apps) == 23 and {"luci-app-store", "luci-app-quickstart", "luci-app-ota", "luci-app-fan"} <= apps and
          apps | {"quickstart", "ala1-grow", "docker", "dockerd"} <= packages and
          not {"luci-app-oled", "lcdsimple"} & packages, "package selection")
    check(read("version.latest.v2") == f"[ALA1-{ident}]({ota})\nSHA256: {digest(update)}", "OTA index")
    check(read("SHA256SUMS-ota").splitlines() ==
          [digest(dest / n) + "  " + n for n in (ota, "metadata.json", "version.latest.v2", "version.index.v2")], "OTA hashes")
    crc, raw = 0, hashlib.sha256()
    with factory.open("rb") as src, update.open("rb") as upd:
        while block := src.read(1 << 20):
            check(block == upd.read(len(block)), "different OTA payload")
            crc = zlib.crc32(block, crc)
        tail = bytes(8) + (dest / "metadata.json").read_bytes()
        check(upd.read(len(tail)) == tail, "fwtool metadata")
        trailer = struct.pack(">4sIB3xI", b"FWx0", zlib.crc32(tail, crc) ^ 0xffffffff, 1, len(tail) + 16)
        check(upd.read(17) == trailer, "fwtool trailer/CRC")
    with gzip.open(factory) as src:
        while block := src.read(1 << 20):
            raw.update(block)
    check(read("SHA256SUMS-raw.txt").split() == [raw.hexdigest(), image[:-3]], "uncompressed SHA256")
    print("Verified ALA1 factory, package set, OTA metadata, version index and CRC", ident, flush=True)
    return ident, revision, ota

def publish(run_id):
    check(os.environ.get("GITHUB_REPOSITORY") == REPO and re.fullmatch("[0-9]+", run_id), "repository or ID")
    run = api("actions/runs/" + run_id)
    check(run["head_repository"]["full_name"] == REPO and run["head_branch"] == BRANCH and
          run["event"] in ("workflow_dispatch", "schedule") and run["path"] in workflows and
          run["conclusion"] == "success" and run["status"] == "completed", "untrusted run")
    monitor = run["path"] == workflows[1]
    head = run["head_sha"]
    name = f"ala1-emmc-{run['run_number']}-{run['run_attempt']}"
    artifacts = api(f"actions/runs/{run_id}/artifacts?per_page=100")["artifacts"]
    matches = [a for a in artifacts if a["name"] == name and not a["expired"]]
    if monitor and not matches and not any(a["name"].startswith("ala1-emmc-") for a in artifacts):
        print("No new firmware in this monitor run.")
        return
    check(len(matches) == 1 and ancestor(BASE, head), "missing or pre-OTA artifact")
    a = matches[0]
    check(a["size_in_bytes"] < 1100 << 20 and a["workflow_run"]["id"] == int(run_id), "artifact origin")
    with tempfile.TemporaryDirectory() as tmp:
        dest = Path(tmp) / "assets"
        dest.mkdir()
        arc = Path(tmp) / "verified.zip"
        with arc.open("wb") as f:
            subprocess.run(["gh", "api", "--allow-escape-sequences",
                            f"repos/{REPO}/actions/artifacts/{a['id']}/zip"], stdout=f, check=True)
        check(arc.stat().st_size == a["size_in_bytes"] and "sha256:" + digest(arc) == a["digest"], "artifact SHA256")
        ident, revision, ota = validate(arc, dest, head, monitor)
        check(ancestor(head, revision) and ancestor(revision, BRANCH), "candidate was not promoted")
        tag = "ala1-" + ident
        releases = api("releases?per_page=100")
        for r in releases:
            t = r["tag_name"]
            if re.fullmatch(r"ala1-[0-9]{14}", t) and not r["draft"] and t >= tag:
                print("Already published this or a later build", t)
                return
        notes = (f"Linkfog ALA1 eMMC 专用，社区构建。构建记录 https://github.com/{REPO}/actions/runs/{run_id}\n\n"
                 f"* 在线升级包为 {ota}，仅用于已验证分区布局的 ALA1。请先备份、保留配置，校验不通过请停止，禁止强刷。\n"
                 f"* 全盘线刷包为 {image}，解压后为 1 GiB，线刷会覆盖原有分区和数据。首次开机将 /overlay 扩到 2 GiB，余下未分配。OTA 保持已有分区大小。\n"
                 "* 含 iStore、QuickStart、风扇应用等 23 个 LuCI 应用，不含 OLED。风扇控制取决于硬件驱动。\n"
                 "* 已完成构建和镜像离线校验，未随发布自动执行实机刷机。校验值见 SHA256SUMS 和 SHA256SUMS-ota。")
        args = ["--repo", REPO]
        # Pin the tag separately. Passing an older SHA as target_commitish
        # can require workflow-write access, even if that tag already exists.
        ref = "refs/tags/" + tag
        tags = [t for t in api("git/matching-refs/tags/" + tag) if t["ref"] == ref]
        if not tags:
            check(api("branches/" + BRANCH)["commit"]["sha"] == revision,
                  "branch advanced; an exact reviewed tag is required")
            gh("api", "--method", "POST", f"repos/{REPO}/git/refs", "-f", "ref=" + ref, "-f", "sha=" + revision)
        check(api("git/ref/tags/" + tag)["object"]["sha"] == revision, "tag revision")
        gh("release", "create", tag, *args, "--draft", "--verify-tag", "--notes", notes,
           "--title", "Linkfog ALA1 · iStoreOS 25.12 · " + ident, *map(str, sorted(dest.iterdir())))
        draft = json.loads(gh("release", "view", tag, *args, "--json", "assets,isDraft"))
        check(draft["isDraft"] and {a["name"]: a["size"] for a in draft["assets"]} ==
              {f.name: f.stat().st_size for f in dest.iterdir()}, "uploaded assets")
        gh("release", "edit", tag, *args, "--draft=false", "--latest")
        print("Published", f"https://github.com/{REPO}/releases/tag/{tag}")

if __name__ == "__main__":
    publish(sys.argv[1])

