#!/usr/bin/env python3
"""Create a short-lived presigned PUT URL for the quarantine R2 bucket.

Usage:
    uv run --with boto3 python scripts/presign_put.py --key quarantine/<uuid>.mp4

The URL is printed to stdout and is a temporary credential: do not commit it,
paste it into logs, or share it. The command needs R2 credentials in backend/.env.
"""

from __future__ import annotations

import argparse
import sys

from r2_common import BUCKET, ConfigError, build_client, load_config, validate_quarantine_key

EXPIRY_SECONDS = 15 * 60


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Generate a presigned PUT URL for gripquest-quarantine (valid for 15 minutes)."
    )
    parser.add_argument(
        "--key", required=True, help="Object key, for example quarantine/<uuid>.mp4"
    )
    return parser.parse_args()


def main() -> int:
    args = parse_args()
    try:
        key = validate_quarantine_key(args.key)
        config = load_config()
    except (ValueError, ConfigError) as error:
        print(f"error: {error}", file=sys.stderr)
        return 2

    client = build_client(config)
    url = client.generate_presigned_url(
        "put_object",
        Params={"Bucket": BUCKET, "Key": key},
        ExpiresIn=EXPIRY_SECONDS,
        HttpMethod="PUT",
    )

    print(f"bucket: {BUCKET}", file=sys.stderr)
    print(f"key: {key}", file=sys.stderr)
    print(f"expires_in_seconds: {EXPIRY_SECONDS}", file=sys.stderr)
    print("Presigned PUT URL (temporary credential, stdout only):", file=sys.stderr)
    print(url)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
