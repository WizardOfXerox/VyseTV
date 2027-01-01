"""Writes the list of engines VyseTV reads (cloudstream.json), from build_pack.py's .json files.

    python tool/cloudstream/make_list.py --packs <folder> --urls https://one.example/cs https://two.example/cs --out cloudstream.json

It signs nothing. The list only counts once it is signed with the release key, the way the list
of updates is: `cloudstream.json.sig`, beside it, is the signature in base64. The command to sign
it is printed; whoever holds the key runs it.
"""

import argparse, json
from pathlib import Path


def main():
    a = argparse.ArgumentParser()
    a.add_argument("--packs", required=True)
    a.add_argument("--urls", nargs="+", required=True, help="where the zips are, tried in this order")
    a.add_argument("--out", required=True)
    o = a.parse_args()
    if not all(u.startswith("https://") for u in o.urls):
        raise SystemExit("every address has to start with https://")
    packs = {}
    for f in sorted(Path(o.packs).glob("cloudstream-*.json")):
        p = json.loads(f.read_text(encoding="utf-8"))
        if p["key"] in packs and packs[p["key"]]["version"] >= p["version"]:
            continue
        packs[p["key"]] = {
            "version": p["version"], "urls": [f"{u.rstrip('/')}/{p['file']}" for u in o.urls],
            "size": p["size"], "unpacked": p["unpacked"], "sha256": p["sha256"],
        }
    if not packs:
        raise SystemExit("no packs there")
    Path(o.out).write_text(json.dumps({"what": "vyse-cloudstream-engine", "packs": packs}, indent=2) + "\n", encoding="utf-8", newline="\n")
    print(f"{o.out}: {', '.join(packs)}")
    print("To sign it (with the release key):")
    print(f"  openssl dgst -sha256 -sign <release key> {o.out} | openssl base64 -A > {o.out}.sig")


if __name__ == "__main__":
    main()
