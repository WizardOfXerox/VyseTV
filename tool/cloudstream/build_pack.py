"""Puts one computer's CloudStream engine together: a small Java and the engine's own files.

    python tool/cloudstream/build_pack.py --jars <engine-jvm/build/dist/lib> --jdk <a full JDK 21> --version 1 --out <folder>

The Java is cut out of the JDK given (jlink), so run it once per system with that system's JDK:
on it, or on any system with --jmods <that JDK's jmods folder> and --key linux-x64 and so on.
Android takes no Java: `--apk <native/cloudstream/android-pack/build/outputs/apk/release/….apk> --version 1
--out <folder>` puts its engine together. An iPhone's Java is in the app, if anywhere: `--key ios` has the
engine's own files alone.

It writes `cloudstream-<key>-<version>.zip` and a small .json that make_list.py reads. The zip is
the same, byte for byte, for the same input.
"""

import argparse, hashlib, json, os, platform, shutil, subprocess, sys, zipfile
from pathlib import Path

# every standard module, and those of the JDK that extensions are known to use
MODULES = "java.se,jdk.unsupported,jdk.crypto.ec,jdk.charsets,jdk.localedata,jdk.dynalink,jdk.zipfs"


def here():
    arch = "arm64" if platform.machine().lower() in ("arm64", "aarch64") else "x64"
    return {"Windows": "windows", "Linux": "linux", "Darwin": "macos"}[platform.system()] + "-" + arch


def main():
    a = argparse.ArgumentParser()
    a.add_argument("--apk", help="Android's engine; nothing else is needed for it")
    a.add_argument("--jars")
    a.add_argument("--jdk", help="the JDK whose jlink runs")
    a.add_argument("--jmods", help="another system's jmods (the same Java version)")
    a.add_argument("--key", default=here())
    a.add_argument("--version", type=int, required=True)
    a.add_argument("--out", required=True)
    o = a.parse_args()
    if o.apk:
        o.key = "android"
    elif not o.jars or not (o.jdk or o.key == "ios"):
        a.error("--jars and --jdk, or --jars and --key ios, or --apk")
    out = Path(o.out)
    home = out / f"engine-{o.key}"
    if home.exists():
        shutil.rmtree(home)
    home.mkdir(parents=True)
    if o.apk:
        shutil.copyfile(o.apk, home / "engine.apk")
    else:
        if o.key != "ios":
            jlink = Path(o.jdk) / "bin" / ("jlink.exe" if os.name == "nt" else "jlink")
            subprocess.run(
                [str(jlink), "--module-path", o.jmods or str(Path(o.jdk) / "jmods"), "--add-modules", MODULES, "--strip-java-debug-attributes",
                 "--no-man-pages", "--no-header-files", "--compress", "zip-9", "--output", str(home / "runtime")],
                check=True,
            )
        lib = home / "lib"
        lib.mkdir()
        # (the "compose" folder beside them is only for the settings screens of some extensions)
        for j in sorted(Path(o.jars).glob("*.jar")):
            shutil.copyfile(j, lib / j.name)
    here_ = Path(__file__).resolve().parent
    for name in ("LICENSE", "NOTICE.md"):
        shutil.copyfile(here_ / name, home / name)
    target = out / f"cloudstream-{o.key}-{o.version}.zip"
    total = 0
    with zipfile.ZipFile(target, "w", zipfile.ZIP_DEFLATED, compresslevel=9) as z:
        for f in sorted(p for p in home.rglob("*") if p.is_file()):
            data = f.read_bytes()  # (a link, as some of Java's licence files are, goes in as the file)
            total += len(data)
            i = zipfile.ZipInfo(f.relative_to(home).as_posix(), (2026, 1, 1, 0, 0, 0))
            i.compress_type = zipfile.ZIP_DEFLATED
            i.create_system = 3
            i.external_attr = (0o755 if "/bin/" in f"/{i.filename}" or f.name == "jspawnhelper" else 0o644) << 16
            z.writestr(i, data)
    body = target.read_bytes()
    about = {"key": o.key, "version": o.version, "file": target.name, "size": len(body), "unpacked": total, "sha256": hashlib.sha256(body).hexdigest()}
    (out / f"{target.stem}.json").write_text(json.dumps(about, indent=2) + "\n", encoding="utf-8")
    print(f"{target}: {len(body) / 1e6:.1f} MB, {total / 1e6:.1f} MB unpacked")


if __name__ == "__main__":
    sys.exit(main())
