#!/usr/bin/env python3
"""Validate and format CI/release build versions and update script/Config/Version.lua."""

from __future__ import annotations

import argparse
import os
import re
import sys
from pathlib import Path

VERSION_RE = re.compile(r"^[0-9A-Za-z][0-9A-Za-z._-]*\Z")
DISALLOWED_BRANCH_CHARS_RE = re.compile(r"[^0-9A-Za-z._-]+")
VERSION_LUA_RE = re.compile(r'Config\.gameVersion\s*=\s*"[^"]*"')


def validate_version(value: str, label: str = "build version") -> str:
    """Ensure value matches the strict safe version allowlist."""
    if not VERSION_RE.match(value):
        raise ValueError(
            f"Invalid {label}: {value!r} "
            "(must match ^[0-9A-Za-z][0-9A-Za-z._-]*$)"
        )
    return value


def sanitize_branch(branch: str) -> str:
    """Sanitize a git branch name into an allowlisted version segment."""
    sanitized = DISALLOWED_BRANCH_CHARS_RE.sub("-", branch).strip("._-")
    if not sanitized:
        raise ValueError(
            f"Invalid branch name: {branch!r} "
            "(no allowlisted characters remain after sanitization)"
        )
    return validate_version(sanitized, label="sanitized branch")


def compute_release_build(
    github_ref: str, next_version: str, sha_short: str, signed: bool = False
) -> tuple[str, str, str]:
    """Compute and validate (build, kind, tag) for release.yaml.

    A version tag must name the version in Cargo.toml (or a pre-release of
    it, `v0.8.0-rc.1` for 0.8.0); a release's archives would otherwise say one
    version and its game another. `signed` on main is a signed release of the
    Cargo.toml version, published under `v<version>`.
    """
    if github_ref.startswith("refs/tags/v"):
        tag = github_ref[len("refs/tags/") :]
        build = tag[1:]
        kind = "tagged"
        validate_version(tag, label="release tag")
        validate_version(build, label="release build version")
        validate_version(next_version, label="package version")
        if build != next_version and not build.startswith(f"{next_version}-"):
            raise ValueError(
                f"Release tag {tag!r} does not match the version in Cargo.toml "
                f"({next_version!r}). Bump the version first (Actions > Bump Patch "
                "Version / Bump Minor Version), then release it."
            )
        return build, kind, tag

    if github_ref == "refs/heads/main":
        validate_version(next_version, label="package version")
        if signed:
            return next_version, "tagged", f"v{next_version}"
        validate_version(sha_short, label="short commit SHA")
        tag = "latest"
        build = f"{next_version}-{sha_short}"
        kind = "nightly"
        validate_version(build, label="nightly build version")
        return build, kind, tag

    raise ValueError(
        f"Refusing to run release build for ref {github_ref!r}: "
        "release.yaml only allows 'refs/heads/main' (nightly) or 'refs/tags/v*' (tagged release). "
        "Run release.yaml from 'main' to publish a nightly, or use .github/workflows/ci.yaml "
        "for non-publishing branch builds."
    )


def compute_ci_build(
    github_head_ref: str, github_ref: str, next_version: str, sha_short: str
) -> str:
    """Compute and validate the build string for ci.yaml."""
    validate_version(next_version, label="package version")
    validate_version(sha_short, label="short commit SHA")

    raw_branch = github_head_ref if github_head_ref else github_ref
    for prefix in ("refs/heads/", "refs/tags/"):
        if raw_branch.startswith(prefix):
            raw_branch = raw_branch[len(prefix) :]
            break

    branch = sanitize_branch(raw_branch)
    build = f"{next_version}-{branch}-{sha_short}"
    return validate_version(build, label="CI build version")


def update_version_lua(lua_path: Path, build_version: str) -> None:
    """Update Config.gameVersion in Version.lua using a literal string replacement."""
    version = validate_version(build_version, label="BUILD_VERSION")
    with lua_path.open("r", encoding="utf-8", newline="") as handle:
        content = handle.read()

    replacement = f'Config.gameVersion = "{version}"'
    updated, count = VERSION_LUA_RE.subn(lambda _: replacement, content, count=1)
    if count != 1:
        raise ValueError(
            f"Could not find Config.gameVersion assignment in {lua_path}"
        )

    with lua_path.open("w", encoding="utf-8", newline="") as handle:
        handle.write(updated)


def _write_github_output(output_path: str | None, fields: dict[str, str]) -> None:
    lines = [f"{key}={value}\n" for key, value in fields.items()]
    if output_path:
        with open(output_path, "a", encoding="utf-8", newline="\n") as handle:
            handle.writelines(lines)
    else:
        sys.stdout.writelines(lines)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Validate CI/release build versions and update Version.lua."
    )
    subparsers = parser.add_subparsers(dest="command", required=True)

    release_parser = subparsers.add_parser(
        "release", help="Compute and validate release.yaml build outputs"
    )
    release_parser.add_argument(
        "--github-output",
        default=os.environ.get("GITHUB_OUTPUT"),
        help="Path to GITHUB_OUTPUT file",
    )

    ci_parser = subparsers.add_parser(
        "ci", help="Compute and validate ci.yaml build outputs"
    )
    ci_parser.add_argument(
        "--github-output",
        default=os.environ.get("GITHUB_OUTPUT"),
        help="Path to GITHUB_OUTPUT file",
    )

    lua_parser = subparsers.add_parser(
        "update-lua", help="Update Config.gameVersion in Version.lua from BUILD_VERSION"
    )
    lua_parser.add_argument("lua_path", type=Path, help="Path to Version.lua")

    args = parser.parse_args(argv)

    try:
        if args.command == "release":
            release_kind = os.environ.get("RELEASE_KIND", "") or "nightly"
            if release_kind not in ("nightly", "signed"):
                raise ValueError(
                    f"Invalid RELEASE_KIND {release_kind!r} (expected 'nightly' or 'signed')"
                )
            build, kind, tag = compute_release_build(
                github_ref=os.environ.get("GITHUB_REF", ""),
                next_version=os.environ.get("NEXT_VERSION", ""),
                sha_short=os.environ.get("SHA_SHORT", ""),
                signed=release_kind == "signed",
            )
            print(f"A {kind} build: {build}, published as '{tag}'")
            _write_github_output(
                args.github_output,
                {"build": build, "kind": kind, "tag": tag},
            )
        elif args.command == "ci":
            build = compute_ci_build(
                github_head_ref=os.environ.get("GITHUB_HEAD_REF", ""),
                github_ref=os.environ.get("GITHUB_REF", ""),
                next_version=os.environ.get("NEXT_VERSION", ""),
                sha_short=os.environ.get("SHA_SHORT", ""),
            )
            print(build)
            _write_github_output(args.github_output, {"build": build})
        elif args.command == "update-lua":
            update_version_lua(
                lua_path=args.lua_path,
                build_version=os.environ.get("BUILD_VERSION", ""),
            )
    except ValueError as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 1

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
