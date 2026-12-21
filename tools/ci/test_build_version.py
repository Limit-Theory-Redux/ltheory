"""Tests for build_version.py and workflow hardening: run with python3 tools/ci/test_build_version.py"""

import os
import re
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(Path(__file__).resolve().parent))
import build_version  # noqa: E402

EXPR_RE = re.compile(r"\$\{\{[^}]*\}\}")


def _assert_raises_value_error(fn, *args, **kwargs):
    try:
        result = fn(*args, **kwargs)
    except ValueError:
        return
    raise AssertionError(f"Expected ValueError, got {result!r}")


def test_release_valid_tags():
    assert build_version.compute_release_build("refs/tags/v0.2.0", "0.2.0", "abc1234") == (
        "0.2.0",
        "tagged",
        "v0.2.0",
    )
    assert build_version.compute_release_build("refs/tags/v0.2.0-rc.1", "0.2.0", "abc1234") == (
        "0.2.0-rc.1",
        "tagged",
        "v0.2.0-rc.1",
    )
    assert build_version.compute_release_build("refs/tags/v1.0.0_beta.2", "1.0.0_beta.2", "abc1234") == (
        "1.0.0_beta.2",
        "tagged",
        "v1.0.0_beta.2",
    )


def test_release_valid_nightly():
    assert build_version.compute_release_build("refs/heads/main", "0.7.1", "abc1234") == (
        "0.7.1-abc1234",
        "nightly",
        "latest",
    )


def test_release_refuses_a_tag_that_is_not_the_cargo_version():
    for ref in ("refs/tags/v0.8.0", "refs/tags/v0.7.10", "refs/tags/v0.7"):
        try:
            result = build_version.compute_release_build(ref, "0.7.1", "abc1234")
        except ValueError as exc:
            assert "Cargo.toml" in str(exc), str(exc)
        else:
            raise AssertionError(f"Expected ValueError for {ref!r}, got {result!r}")


def test_release_signed_from_main_is_the_cargo_version():
    assert build_version.compute_release_build(
        "refs/heads/main", "0.7.1", "abc1234", signed=True
    ) == ("0.7.1", "tagged", "v0.7.1")
    _assert_raises_value_error(
        build_version.compute_release_build,
        "refs/heads/feature/x",
        "0.7.1",
        "abc1234",
        signed=True,
    )


def test_release_rejects_unsafe_tags():
    bad_tags = [
        "refs/tags/v",
        "refs/tags/v-0.2.0",
        "refs/tags/v0.2.0;id",
        "refs/tags/v0.2.0$(whoami)",
        "refs/tags/v0.2.0`id`",
        'refs/tags/v0.2.0"foo',
        "refs/tags/v0.2.0'foo",
        "refs/tags/v0.2.0 foo",
        "refs/tags/v0.2.0/foo",
        "refs/tags/v0.2.0|cat",
        "refs/tags/v0.2.0&echo",
        "refs/tags/v0.2.0\nfoo",
        "refs/tags/v0.2.0\n",
    ]
    for ref in bad_tags:
        _assert_raises_value_error(
            build_version.compute_release_build, ref, "0.7.1", "abc1234"
        )


def test_release_rejects_unsafe_nightly_components():
    _assert_raises_value_error(
        build_version.compute_release_build, "refs/heads/main", "0.7.1;id", "abc1234"
    )
    _assert_raises_value_error(
        build_version.compute_release_build, "refs/heads/main", "0.7.1", ""
    )


def test_release_rejects_non_main_and_non_version_refs():
    disallowed_refs = [
        "",
        "refs/heads/feature/test",
        "refs/heads/main-copy",
        "refs/heads/release",
        "refs/pull/42/merge",
        "refs/tags/latest",
        "refs/tags/0.2.0",
        "refs/tags/V0.2.0",
    ]
    for ref in disallowed_refs:
        try:
            result = build_version.compute_release_build(ref, "0.7.1", "abc1234")
        except ValueError as exc:
            msg = str(exc)
            assert "main" in msg, f"Expected actionable main guidance in error: {msg}"
            assert ".github/workflows/ci.yaml" in msg, (
                f"Expected ci.yaml guidance in error: {msg}"
            )
        else:
            raise AssertionError(f"Expected ValueError for {ref!r}, got {result!r}")


def test_ci_sanitizes_branch_names():
    assert (
        build_version.compute_ci_build("", "refs/heads/main", "0.7.1", "abc1234")
        == "0.7.1-main-abc1234"
    )
    assert (
        build_version.compute_ci_build(
            "", "refs/heads/feature/render-pass", "0.7.1", "abc1234"
        )
        == "0.7.1-feature-render-pass-abc1234"
    )
    assert (
        build_version.compute_ci_build(
            "fix/a/b/c", "refs/heads/ignored", "0.7.1", "abc1234"
        )
        == "0.7.1-fix-a-b-c-abc1234"
    )
    assert (
        build_version.compute_ci_build(
            "", 'refs/heads/feat/weird$name"quote;id', "0.7.1", "abc1234"
        )
        == "0.7.1-feat-weird-name-quote-id-abc1234"
    )


def test_ci_rejects_empty_or_invalid_components():
    _assert_raises_value_error(
        build_version.compute_ci_build, "", "refs/heads////", "0.7.1", "abc1234"
    )
    _assert_raises_value_error(
        build_version.compute_ci_build, "", "refs/heads/main", "0.7.1/bad", "abc1234"
    )
    _assert_raises_value_error(
        build_version.compute_ci_build, "", "refs/heads/main", "0.7.1", "bad sha"
    )


def test_update_version_lua_literal_replacement():
    original = (ROOT / "script" / "Config" / "Version.lua").read_text(encoding="utf-8")
    with tempfile.TemporaryDirectory() as tmpdir:
        target = Path(tmpdir) / "Version.lua"
        target.write_text(original, encoding="utf-8")

        build_version.update_version_lua(target, "0.2.0-rc.1")
        updated = target.read_text(encoding="utf-8")
        assert '--! Automatically set by a GitHub Action - Don´t modify' in updated
        assert 'Config.gameVersion = "0.2.0-rc.1"' in updated

        # Reject unsafe version strings without modifying the file
        _assert_raises_value_error(
            build_version.update_version_lua, target, '0.2.0"&id'
        )
        assert target.read_text(encoding="utf-8") == updated


def test_update_version_lua_fails_when_assignment_missing():
    with tempfile.TemporaryDirectory() as tmpdir:
        target = Path(tmpdir) / "Version.lua"
        target.write_text("-- empty file\n", encoding="utf-8")
        _assert_raises_value_error(build_version.update_version_lua, target, "0.2.0")


def test_cli_end_to_end():
    script = ROOT / "tools" / "ci" / "build_version.py"
    with tempfile.TemporaryDirectory() as tmpdir:
        out_file = Path(tmpdir) / "github_output.txt"
        env = {
            **os.environ,
            "GITHUB_REF": "refs/tags/v0.2.0-rc.1",
            "NEXT_VERSION": "0.2.0",
            "SHA_SHORT": "abc1234",
        }
        res = subprocess.run(
            [sys.executable, str(script), "release", "--github-output", str(out_file)],
            env=env,
            capture_output=True,
            text=True,
            check=False,
        )
        assert res.returncode == 0, res.stderr
        assert out_file.read_text(encoding="utf-8") == (
            "build=0.2.0-rc.1\nkind=tagged\ntag=v0.2.0-rc.1\n"
        )

        # Nightly on main must succeed
        main_out = Path(tmpdir) / "main_output.txt"
        main_env = {**env, "GITHUB_REF": "refs/heads/main"}
        main_res = subprocess.run(
            [sys.executable, str(script), "release", "--github-output", str(main_out)],
            env=main_env,
            capture_output=True,
            text=True,
            check=False,
        )
        assert main_res.returncode == 0, main_res.stderr
        assert main_out.read_text(encoding="utf-8") == (
            "build=0.2.0-abc1234\nkind=nightly\ntag=latest\n"
        )

        # Feature branch ref must fail cleanly and not touch output file
        branch_out = Path(tmpdir) / "branch_output.txt"
        branch_env = {**env, "GITHUB_REF": "refs/heads/feature/test"}
        branch_res = subprocess.run(
            [sys.executable, str(script), "release", "--github-output", str(branch_out)],
            env=branch_env,
            capture_output=True,
            text=True,
            check=False,
        )
        assert branch_res.returncode != 0
        assert "refs/heads/main" in branch_res.stderr
        assert ".github/workflows/ci.yaml" in branch_res.stderr
        assert not branch_out.exists()

        # Invalid tag must fail cleanly and not touch output file
        bad_out = Path(tmpdir) / "bad_output.txt"
        bad_env = {**env, "GITHUB_REF": "refs/tags/v0.2.0$(id)"}
        bad_res = subprocess.run(
            [sys.executable, str(script), "release", "--github-output", str(bad_out)],
            env=bad_env,
            capture_output=True,
            text=True,
            check=False,
        )
        assert bad_res.returncode != 0
        assert not bad_out.exists()


def _extract_run_blocks(workflow_text: str) -> list[tuple[int, str]]:
    """Extract all run: step blocks from a GitHub Actions workflow YAML file."""
    lines = workflow_text.splitlines()
    blocks: list[tuple[int, str]] = []
    i = 0
    while i < len(lines):
        line = lines[i]
        m = re.match(r"^(\s*)run:\s*(.*)$", line)
        if m:
            indent = len(m.group(1))
            rest = m.group(2).strip()
            if rest and not rest.startswith("|") and not rest.startswith(">"):
                blocks.append((i + 1, rest))
                i += 1
                continue
            block_lines = []
            start_line = i + 1
            i += 1
            while i < len(lines):
                next_line = lines[i]
                if next_line.strip() == "":
                    block_lines.append("")
                    i += 1
                    continue
                next_indent = len(next_line) - len(next_line.lstrip(" "))
                if next_indent <= indent:
                    break
                block_lines.append(next_line)
                i += 1
            blocks.append((start_line, "\n".join(block_lines)))
        else:
            i += 1
    return blocks


def test_workflows_have_no_expression_injection_or_version_sed():
    workflow_paths = (
        ".github/workflows/_build-platforms.yaml",
        ".github/workflows/release.yaml",
        ".github/workflows/ci.yaml",
    )
    action_paths = (
        ".github/actions/gen-build-version/action.yml",
        ".github/actions/setup-luajit/action.yml",
    )
    for rel_path in workflow_paths + action_paths:
        text = (ROOT / rel_path).read_text(encoding="utf-8")
        run_blocks = _extract_run_blocks(text)
        assert run_blocks, f"Expected run blocks in {rel_path}"
        for line_no, block in run_blocks:
            match = EXPR_RE.search(block)
            assert match is None, (
                f"Found GitHub Actions expression {match.group(0)!r} inside run: "
                f"block at {rel_path}:{line_no}"
            )
            assert "sed " not in block, (
                f"Found sed invocation inside run: block at {rel_path}:{line_no}"
            )

        if rel_path in workflow_paths:
            assert re.search(
                r"^permissions:\n  contents: read$", text, flags=re.MULTILINE
            ), f"Workflow-level permissions: contents: read missing in {rel_path}"


def test_reusable_build_workflow_structure():
    reusable = (ROOT / ".github/workflows/_build-platforms.yaml").read_text(
        encoding="utf-8"
    )
    assert "workflow_call:" in reusable
    assert re.search(
        r"inputs:\n\s+build_version:\n(?:\s+.*\n)*?\s+required: true\n\s+type: string",
        reusable,
    ), "Expected required string input build_version in _build-platforms.yaml"

    job_splits = re.split(r"^  (build-(?:windows|macos|linux)):\s*$", reusable, flags=re.MULTILINE)
    assert len(job_splits) == 7, "Expected build-windows, build-macos, and build-linux jobs"
    jobs = {job_splits[i]: job_splits[i + 1] for i in range(1, len(job_splits), 2)}
    assert set(jobs) == {"build-windows", "build-macos", "build-linux"}

    for job_name, body in jobs.items():
        update_pos = body.find(
            'tools/ci/build_version.py update-lua "${GITHUB_WORKSPACE}/script/Config/Version.lua"'
        )
        build_pos = body.find("./build.sh --run-tests")
        assert update_pos != -1, f"{job_name} is missing update-lua step"
        assert build_pos != -1, f"{job_name} is missing ./build.sh step"
        assert update_pos < build_pos, (
            f"{job_name} must run update-lua before ./build.sh"
        )
        assert "BUILD_VERSION: ${{ inputs.build_version }}" in body, (
            f"{job_name} must pass inputs.build_version to BUILD_VERSION"
        )
        assert "PHX_VERSION: ${{ inputs.build_version }}" in body, (
            f"{job_name} must pass inputs.build_version to PHX_VERSION"
        )

    for artifact in (
        "dev-binaries-windows",
        "meridian-windows",
        "dev-binaries-macos",
        "meridian-macos",
        "dev-binaries-linux",
        "meridian-linux",
    ):
        assert f"name: {artifact}" in reusable, f"Missing artifact {artifact}"

    for caller_path in (".github/workflows/ci.yaml", ".github/workflows/release.yaml"):
        caller = (ROOT / caller_path).read_text(encoding="utf-8")
        for dup_job in ("build-windows:", "build-macos:", "build-linux:"):
            assert dup_job not in caller, (
                f"{caller_path} should not duplicate {dup_job}"
            )
        assert "uses: ./.github/workflows/_build-platforms.yaml" in caller, (
            f"{caller_path} must call _build-platforms.yaml"
        )
        assert "build_version: ${{ needs.gen-build-version.outputs.build }}" in caller, (
            f"{caller_path} must pass gen-build-version.outputs.build"
        )

    release = (ROOT / ".github/workflows/release.yaml").read_text(encoding="utf-8")
    assert re.search(
        r"release:\n(?:\s+.*\n)*?\s+needs:\n\s+- gen-build-version\n\s+- build-platforms",
        release,
    ), "release job must depend on gen-build-version and build-platforms"


if __name__ == "__main__":
    tests = [fn for name, fn in sorted(globals().items()) if name.startswith("test_")]
    for fn in tests:
        fn()
    print(f"{len(tests)} build version tests passed.")
