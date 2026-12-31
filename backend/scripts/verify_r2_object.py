#!/usr/bin/env python3
"""Verify that an uploaded R2 object matches a local file by size and SHA-256.

Usage:
    uv run --with boto3 python scripts/verify_r2_object.py \
        --key quarantine/<uuid>.mp4 --file /path/to/video.mp4

The command needs R2 credentials in backend/.env and exits non-zero on mismatch.
"""

from __future__ import annotations

import argparse
import hashlib
import sys
from pathlib import Path

from botocore.exceptions import BotoCoreError, ClientError
from r2_common import (
    BUCKET,
    ConfigError,
    build_client,
    describe_client_error,
    load_config,
    validate_quarantine_key,
)

CHUNK_SIZE = 1024 * 1024


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Compare an object in gripquest-quarantine with a local file."
    )
    parser.add_argument(
        "--key", required=True, help="Object key, for example quarantine/<uuid>.mp4"
    )
    parser.add_argument("--file", required=True, type=Path, help="Local file to compare")
    return parser.parse_args()


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        while chunk := handle.read(CHUNK_SIZE):
            digest.update(chunk)
    return digest.hexdigest()


def main() -> int:
    args = parse_args()
    try:
        key = validate_quarantine_key(args.key)
        config = load_config()
    except (ValueError, ConfigError) as error:
        print(f"error: {error}", file=sys.stderr)
        return 2
    if not args.file.is_file():
        print(f"error: local file not found: {args.file}", file=sys.stderr)
        return 2

    client = build_client(config)
    try:
        head = client.head_object(Bucket=BUCKET, Key=key)
        remote_size = int(head["ContentLength"])
        response = client.get_object(Bucket=BUCKET, Key=key)
        body = response["Body"]
        remote_digest = hashlib.sha256()
        try:
            while chunk := body.read(CHUNK_SIZE):
                remote_digest.update(chunk)
        finally:
            body.close()
    except (ClientError, BotoCoreError) as error:
        message = describe_client_error(error) if isinstance(error, ClientError) else str(error)
        print(f"error: {message}", file=sys.stderr)
        return 1

    local_size = args.file.stat().st_size
    local_sha256 = sha256_file(args.file)
    remote_sha256 = remote_digest.hexdigest()
    size_matches = local_size == remote_size
    hash_matches = local_sha256 == remote_sha256

    print(f"bucket: {BUCKET}")
    print(f"key: {key}")
    print(f"local_size: {local_size}")
    print(f"r2_size: {remote_size}")
    print(f"size_match: {'yes' if size_matches else 'no'}")
    print(f"local_sha256: {local_sha256}")
    print(f"r2_sha256: {remote_sha256}")
    print(f"sha256_match: {'yes' if hash_matches else 'no'}")
    matched = size_matches and hash_matches
    print(f"result: {'MATCH' if matched else 'MISMATCH'}")
    return 0 if matched else 1


if __name__ == "__main__":
    raise SystemExit(main())
