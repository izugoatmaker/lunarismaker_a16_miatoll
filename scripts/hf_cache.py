#!/usr/bin/env python3
"""Hugging Face dataset cache helper for LunarisOS A16 miatoll ROM builds.

Layout on the dataset repo (branch main):
  rom/<kind>/latest.txt
  rom/<kind>/<gen>/<kind>-manifest.txt   (sha256sum-style lines)
  rom/<kind>/<gen>/<kind>-<gen>-part-NNN
where <kind> is "ccache" or "source".
"""
import os
import sys
import shutil
import urllib.parse
import urllib.request
from huggingface_hub import HfApi

REPO = os.environ["HF_REPO"]
TOKEN = os.environ.get("HF_TOKEN")
API = HfApi(token=TOKEN)


def url_for(path: str) -> str:
    return f"https://huggingface.co/datasets/{REPO}/resolve/main/{urllib.parse.quote(path)}"


def download(path: str, out: str) -> None:
    headers = {"Authorization": f"Bearer {TOKEN}"} if TOKEN else {}
    req = urllib.request.Request(url_for(path), headers=headers)
    parent = os.path.dirname(os.path.abspath(out))
    os.makedirs(parent, exist_ok=True)
    with urllib.request.urlopen(req, timeout=300) as r, open(out, "wb") as f:
        shutil.copyfileobj(r, f, length=1024 * 1024 * 8)


def main() -> None:
    if len(sys.argv) < 2:
        print("usage: hf_cache.py <latest|download|upload-gen|set-latest|prune> ...", file=sys.stderr)
        sys.exit(2)
    cmd = sys.argv[1]

    if cmd == "latest":
        kind = sys.argv[2]
        tmp = f"/tmp/hf-latest-{kind}.txt"
        try:
            download(f"rom/{kind}/latest.txt", tmp)
            print(open(tmp).read().strip())
        except Exception as e:  # noqa: BLE001
            print(f"latest {kind} failed: {e}", file=sys.stderr)
            sys.exit(1)

    elif cmd == "download":
        download(sys.argv[2], sys.argv[3])

    elif cmd == "upload-gen":
        kind, gen, dirpath = sys.argv[2], sys.argv[3], sys.argv[4]
        API.upload_folder(
            folder_path=dirpath,
            path_in_repo=f"rom/{kind}/{gen}",
            repo_id=REPO,
            repo_type="dataset",
            commit_message=f"Update {kind} cache {gen}",
        )

    elif cmd == "set-latest":
        kind, gen = sys.argv[2], sys.argv[3]
        tmp = f"/tmp/hf-latest-{kind}.txt"
        with open(tmp, "w") as f:
            f.write(gen + "\n")
        API.upload_file(
            path_or_fileobj=tmp,
            path_in_repo=f"rom/{kind}/latest.txt",
            repo_id=REPO,
            repo_type="dataset",
            commit_message=f"Set latest {kind} cache to {gen}",
        )

    elif cmd == "prune":
        kind, keep = sys.argv[2], int(sys.argv[3])
        prefix = f"rom/{kind}/"
        files = []
        try:
            for item in API.list_repo_tree(
                repo_id=REPO, path_in_repo=f"rom/{kind}", repo_type="dataset", recursive=True
            ):
                p = getattr(item, "path", None)
                if p and hasattr(item, "size") and not p.endswith("latest.txt"):
                    files.append(p)
        except Exception as e:  # noqa: BLE001
            print(f"prune list {kind} failed: {e}", file=sys.stderr)
            return
        gens = sorted(
            {
                p[len(prefix):].split("/", 1)[0]
                for p in files
                if p.startswith(prefix) and "/" in p[len(prefix):]
            },
            reverse=True,
        )
        old = gens[keep:]
        if not old:
            print(f"prune {kind}: nothing to delete (gens={gens})")
            return
        del_paths = [p for p in files if any(p.startswith(f"{prefix}{g}/") for g in old)]
        print(f"prune {kind}: deleting {len(del_paths)} files from gens {old}")
        # huggingface_hub renamed `paths` to `delete_patterns` in newer releases.
        import inspect

        params = inspect.signature(API.delete_files).parameters
        key = "delete_patterns" if "delete_patterns" in params else "paths"
        API.delete_files(
            repo_id=REPO,
            repo_type="dataset",
            **{key: del_paths},
            commit_message=f"Prune old {kind} cache generations",
        )

    else:
        print(f"unknown command: {cmd}", file=sys.stderr)
        sys.exit(2)


if __name__ == "__main__":
    main()
