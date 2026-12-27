#!/usr/bin/env python3
"""Upload a file (splitting into parts only if the single upload is rejected) to Gofile.

Uses only the Python standard library plus curl for the multipart upload.
Usage: gofile_upload.py <file> [folder-name]
Prints GOFILE_URL=<download page> on success.
"""
import json
import os
import shutil
import subprocess
import sys
import time
import urllib.request

API = "https://api.gofile.io"
SPLIT_LIMIT = 1900 * 1024 * 1024  # split files larger than this if single upload fails


def http_json(url, payload=None, token=None, timeout=60):
    headers = {"Accept": "application/json"}
    data = None
    if payload is not None:
        data = json.dumps(payload).encode()
        headers["Content-Type"] = "application/json"
    if token:
        headers["Authorization"] = "Bearer " + token
    req = urllib.request.Request(url, data=data, headers=headers,
                                 method="POST" if data is not None else "GET")
    last = None
    for attempt in range(5):
        try:
            with urllib.request.urlopen(req, timeout=timeout) as resp:
                return json.loads(resp.read().decode())
        except Exception as exc:  # noqa: BLE001
            last = exc
            time.sleep(3 * (attempt + 1))
    raise RuntimeError(f"request failed: {url}: {last}")


def new_account():
    r = http_json(f"{API}/accounts", {}, timeout=60)
    if r.get("status") != "ok":
        raise RuntimeError(f"account creation failed: {r}")
    return r["data"]["token"], r["data"]["rootFolder"]


def pick_server():
    r = http_json(f"{API}/servers")
    servers = (r.get("data") or {}).get("servers") or []
    if not servers:
        raise RuntimeError(f"no upload servers: {r}")
    return servers[0]["name"]


def create_folder(token, parent, name):
    r = http_json(f"{API}/contents/createFolder",
                  {"parentFolderId": parent, "folderName": name, "public": True}, token=token)
    if r.get("status") != "ok":
        raise RuntimeError(f"createFolder failed: {r}")
    return r["data"]["id"]


def upload_file(token, server, folder_id, path):
    url = f"https://{server}.gofile.io/contents/uploadfile"
    cmd = [
        "curl", "-sS", "--retry", "5", "--retry-delay", "5",
        "--retry-all-errors", "--max-time", "7200",
        "-X", "POST", url,
        "-H", f"Authorization: Bearer {token}",
        "-F", f"folderId={folder_id}",
        "-F", f"file=@{path}",
    ]
    out = subprocess.run(cmd, capture_output=True, text=True)
    if out.returncode != 0:
        return {"status": "error", "message": out.stderr.strip()[-500:]}
    try:
        return json.loads(out.stdout)
    except Exception:  # noqa: BLE001
        return {"status": "error", "message": out.stdout[:500]}


def main():
    if len(sys.argv) < 2:
        print("usage: gofile_upload.py <file> [folder-name]", file=sys.stderr)
        return 2
    path = sys.argv[1]
    if not os.path.isfile(path):
        print(f"file not found: {path}", file=sys.stderr)
        return 2
    size = os.path.getsize(path)
    folder_name = sys.argv[2] if len(sys.argv) > 2 else os.path.basename(path)

    token, root = new_account()
    server = pick_server()
    folder_id = create_folder(token, root, folder_name)
    print(f"gofile: uploading {path} ({size} bytes) to folder {folder_id}", flush=True)

    r = upload_file(token, server, folder_id, path)
    if r.get("status") == "ok" and (r.get("data") or {}).get("downloadPage"):
        data = r["data"]
        print(f"GOFILE_URL={data['downloadPage']}")
        print(f"GOFILE_NAME={data.get('name', os.path.basename(path))}")
        print(f"GOFILE_SIZE={size}")
        return 0

    print(f"gofile: single-file upload failed: {r}", file=sys.stderr, flush=True)
    if size <= SPLIT_LIMIT:
        return 1

    # Fallback: split into <1.9 GiB parts and upload all into a fresh folder.
    print("gofile: splitting into parts and retrying", file=sys.stderr, flush=True)
    token, root = new_account()
    server = pick_server()
    folder_id = create_folder(token, root, folder_name)
    parts_dir = os.path.join(os.path.dirname(path) or ".", "gofile_parts")
    shutil.rmtree(parts_dir, ignore_errors=True)
    os.makedirs(parts_dir, exist_ok=True)
    prefix = os.path.join(parts_dir, os.path.basename(path) + "-part-")
    subprocess.run(["split", "-b", "1900M", "-d", "-a", "2", path, prefix], check=True)
    parts = sorted(os.path.join(parts_dir, p) for p in os.listdir(parts_dir))
    page = None
    for part in parts:
        print(f"gofile: uploading part {os.path.basename(part)}", flush=True)
        pr = upload_file(token, server, folder_id, part)
        if pr.get("status") != "ok":
            print(f"gofile: part upload failed: {pr}", file=sys.stderr)
            return 1
        page = (pr.get("data") or {}).get("downloadPage") or page
        os.remove(part)
    shutil.rmtree(parts_dir, ignore_errors=True)
    if not page:
        return 1
    print(f"GOFILE_URL={page}")
    print(f"GOFILE_PARTS={len(parts)}")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception as exc:  # noqa: BLE001
        print(f"gofile upload error: {exc}", file=sys.stderr)
        sys.exit(1)
