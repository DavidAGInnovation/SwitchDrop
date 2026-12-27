"""Reproduce the offline DLC catalog from the pinned TitleDB metadata."""
import argparse
from collections import defaultdict
import hashlib
import json
from pathlib import Path
import re
from urllib.request import urlopen

REVISION = "78681d452e2002a9911b3ca6b4caddb4e25febcd"
DIGESTS = {
    "cnmts.json": "bb3327e79b61a58768331d2dcf4c36fffa1cd8da5885fe1cf2fc7e92086a3aed",
    "ncas.json": "ee777066a52f088018d4d6e5b5dbcdbc1a25eeec49bf4595c3072cac0218fe47",
    "LICENSE": "55995f3a0fca47c7410c70764c5d99d237b8765551b2fd2f09d94736b87b6e45",
}
OUTPUT = Path(__file__).resolve().parents[1] / "Sources/SwitchDrop/Catalog"


def read(name, folder):
    if folder:
        data = (folder / name).read_bytes()
    else:
        with urlopen(f"https://raw.githubusercontent.com/blawar/titledb/{REVISION}/{name}", timeout=90) as response:
            data = response.read()
    if hashlib.sha256(data).hexdigest() != DIGESTS[name]:
        raise ValueError(f"Unexpected digest for {name}")
    return data


def rows(cnmts, ncas):
    metas = defaultdict(list)
    for cid, item in ncas.items():
        if item.get("contentType") == 1:  # NCA Meta
            metas[item["titleId"].lower()].append(cid)
    for tid, versions in sorted(cnmts.items()):
        # The NCA index omits version. Never pair two versions by ordering.
        if len(versions) != 1 or len(metas[tid]) != 1 or not re.fullmatch("0100[0-9a-f]{12}", tid):
            continue
        version, row = next(iter(versions.items()))
        parent = f"{int(tid, 16) & ~0x1fff:016x}"
        if (row.get("titleType") != 130 or row["titleId"].lower() != tid or
                str(row["version"]) != version or not 0 <= int(version) <= 0xffffffff or
                int(tid, 16) & 0x1fff < 0x1000 or row.get("otherApplicationId", "").lower() != parent or
                row.get("metaEntries")):
            continue
        meta = metas[tid][0]
        payloads = row["contentEntries"]
        ids = [p["ncaId"] for p in payloads]
        if (not 1 <= len(ids) <= 16 or len(set(ids)) != len(ids) or meta in ids or
                any(p["type"] != 2 for p in payloads) or
                any(ncas.get(cid, {}).get("contentType") != 5 or
                    ncas[cid]["titleId"].lower() != tid for cid in ids)):
            continue
        if any(not re.fullmatch("[0-9a-f]{32}", cid) or int(cid, 16) == 0 or ncas[cid]["size"] <= 0
               for cid in [meta] + ids):
            raise ValueError("Invalid archive entry")
        yield "\t".join([meta, tid, version, parent, *sorted(ids)]) + "\n"


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, help="Local directory with pinned inputs")
    parser.add_argument("--check", action="store_true", help="Compare without writing")
    args = parser.parse_args()
    license_text = read("LICENSE", args.source)
    data = "".join(rows(json.loads(read("cnmts.json", args.source)),
                        json.loads(read("ncas.json", args.source)))).encode("ascii")
    if not data:
        raise ValueError("Empty catalog")
    print(len(data.splitlines()), "records. SHA-256", hashlib.sha256(data).hexdigest())
    for name, blob in [("DLC.tsv", data), ("TitleDB-LICENSE.txt", license_text)]:
        path = OUTPUT / name
        if args.check:
            if path.read_bytes() != blob:
                raise ValueError(f"{name} differs from pinned inputs")
        else:
            path.write_bytes(blob)
