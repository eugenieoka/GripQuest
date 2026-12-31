"""Shared helpers for local Cloudflare R2 spike scripts.

Run the scripts with ``uv run --with boto3 python scripts/<name>.py``.
"""

from __future__ import annotations

import re
from dataclasses import dataclass
from pathlib import Path

import boto3
from botocore.config import Config
from botocore.exceptions import ClientError

BUCKET = "gripquest-quarantine"
KEY_PREFIX = "quarantine/"
ENV_PATH = Path(__file__).resolve().parents[1] / ".env"
REQUIRED_ENV_VARS = ("R2_ACCOUNT_ID", "R2_ACCESS_KEY_ID", "R2_SECRET_ACCESS_KEY")
_KEY_PATTERN = re.compile(r"quarantine/[A-Za-z0-9][A-Za-z0-9._/-]*")


class ConfigError(RuntimeError):
    """Raised when local R2 configuration is missing or incomplete."""


@dataclass(frozen=True)
class R2Config:
    account_id: str
    access_key_id: str
    secret_access_key: str

    @property
    def endpoint_url(self) -> str:
        return f"https://{self.account_id}.r2.cloudflarestorage.com"


def _parse_env_file(path: Path) -> dict[str, str]:
    values: dict[str, str] = {}
    for raw_line in path.read_text(encoding="utf-8").splitlines():
        line = raw_line.strip()
        if not line or line.startswith("#"):
            continue
        if line.startswith("export "):
            line = line.removeprefix("export ").lstrip()
        name, separator, value = line.partition("=")
        if not separator:
            continue
        value = value.strip()
        if len(value) >= 2 and value[0] == value[-1] and value[0] in {"'", '"'}:
            value = value[1:-1]
        values[name.strip()] = value
    return values


def load_config(env_path: Path = ENV_PATH) -> R2Config:
    if not env_path.is_file():
        raise ConfigError(
            f"{env_path} not found; copy .env.example to .env and fill in R2 credentials"
        )
    values = _parse_env_file(env_path)
    missing = [
        name
        for name in REQUIRED_ENV_VARS
        if not values.get(name) or values[name].startswith("replace-with-")
    ]
    if missing:
        raise ConfigError(f"missing or placeholder values in {env_path}: {', '.join(missing)}")
    return R2Config(
        account_id=values["R2_ACCOUNT_ID"],
        access_key_id=values["R2_ACCESS_KEY_ID"],
        secret_access_key=values["R2_SECRET_ACCESS_KEY"],
    )


def build_client(config: R2Config):
    return boto3.client(
        "s3",
        endpoint_url=config.endpoint_url,
        aws_access_key_id=config.access_key_id,
        aws_secret_access_key=config.secret_access_key,
        region_name="auto",
        config=Config(signature_version="s3v4", s3={"addressing_style": "path"}),
    )


def validate_quarantine_key(key: str) -> str:
    segments = key.split("/")
    if not _KEY_PATTERN.fullmatch(key) or any(part in {"", ".", ".."} for part in segments[1:]):
        raise ValueError("key must look like quarantine/<name>.mp4 (letters, digits, . _ - only)")
    return key


def describe_client_error(error: ClientError) -> str:
    details = error.response.get("Error", {})
    code = details.get("Code", "unknown")
    message = details.get("Message", str(error))
    status = error.response.get("ResponseMetadata", {}).get("HTTPStatusCode")
    prefix = f"HTTP {status}, {code}" if status else code
    return f"{prefix}: {message}"
