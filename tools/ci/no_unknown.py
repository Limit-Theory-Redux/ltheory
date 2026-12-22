#!/usr/bin/env python3
"""Strict zero-tolerance check and flake filter for LuaLS `no-unknown` diagnostics.

When LuaLS cannot infer a concrete type for an expression, it types it as
`unknown` and silently skips `undefined-field`, `need-check-nil`, and
`param-type-mismatch` checks on everything derived from it.

Every confirmed `no-unknown` diagnostic is enforced strictly with zero allowance.
"""

from __future__ import annotations

from typing import Iterable, Protocol, TypeVar

DIAGNOSTIC_CODE = "no-unknown"


class _HasFileAndCode(Protocol):
    @property
    def file(self) -> str: ...
    @property
    def code(self) -> str: ...


class _HasLocation(Protocol):
    @property
    def file(self) -> str: ...
    @property
    def line(self) -> int: ...
    @property
    def col(self) -> int: ...


T = TypeVar("T", bound=_HasFileAndCode)
L = TypeVar("L", bound=_HasLocation)


def partition_diagnostics(diagnostics: Iterable[T]) -> tuple[list[T], dict[str, list[T]]]:
    """Split `no-unknown` diagnostics from all other LuaLS diagnostics."""
    other: list[T] = []
    by_file: dict[str, list[T]] = {}
    for diag in diagnostics:
        if diag.code == DIAGNOSTIC_CODE:
            by_file.setdefault(diag.file, []).append(diag)
        else:
            other.append(diag)
    return other, by_file


def intersect_findings(
    first: dict[str, list[L]],
    second: dict[str, list[L]],
) -> dict[str, list[L]]:
    """Keep only `no-unknown` diagnostics present at the same (file, line, col) in both runs.

    LuaLS 3.19.2's type inference can occasionally emit spurious `no-unknown`
    diagnostics on cyclic self-reassignments depending on Lua 5.4's randomized
    `pairs()` hash order. Intersecting two independent passes filters out
    hash-order flakes while retaining every deterministic `no-unknown` site.
    """
    confirmed: dict[str, list[L]] = {}
    for file, diags in first.items():
        other = second.get(file)
        if not other:
            continue
        other_positions = {(d.line, d.col) for d in other}
        kept = [d for d in diags if (d.line, d.col) in other_positions]
        if kept:
            confirmed[file] = kept
    return confirmed
