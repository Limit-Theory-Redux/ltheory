"""Tests for workflow_hardening_check.py: run with python3 tools/ci/test_workflow_hardening_check.py"""
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import workflow_hardening_check  # noqa: E402


def check(text: str, path: str = ".github/workflows/example.yaml") -> list[str]:
    return workflow_hardening_check.check_text(path, text)


def test_valid_two_space_workflow_with_caller_job_passes():
    wf = """\
name: CI
concurrency:
  group: ${{ github.workflow }}-${{ github.ref }}
  cancel-in-progress: true
jobs:
  lint:
    runs-on: ubuntu-latest
    timeout-minutes: 15
    steps:
      - run: echo ok
  build-platforms:
    needs: lint
    uses: ./.github/workflows/_build-platforms.yaml
"""
    assert not check(wf)


def test_valid_four_space_workflow_passes():
    wf = """\
name: Data Check
jobs:
    data-check:
        name: Data Check
        runs-on: ubuntu-latest
        timeout-minutes: 15 # inline comment
        steps:
            - run: echo ok
    simulation-smoke:
        runs-on: ubuntu-latest
        timeout-minutes: 15
        steps:
            - run: echo ok
"""
    assert not check(wf)


def test_timeout_before_runs_on_passes():
    wf = """\
jobs:
  check:
    timeout-minutes: 10
    runs-on: ubuntu-latest
    steps:
      - run: echo ok
"""
    assert not check(wf)


def test_missing_timeout_fails_with_file_line_and_job():
    wf = """\
name: Example
jobs:
  build-linux:
    runs-on: ubuntu-22.04
    steps:
      - run: echo ok
"""
    found = check(wf)
    assert len(found) == 1
    assert found[0].startswith(".github/workflows/example.yaml:3:")
    assert "build-linux" in found[0]
    assert "timeout-minutes" in found[0]


def test_step_level_timeout_does_not_satisfy_job_timeout():
    wf = """\
jobs:
  lint:
    runs-on: ubuntu-latest
    steps:
      - name: Slow step
        timeout-minutes: 5
        run: echo ok
"""
    found = check(wf)
    assert len(found) == 1
    assert "lint" in found[0]


def test_invalid_timeout_values_fail():
    for bad in ("0", "-5", "15.5", "ten", '"10"', ""):
        wf = f"""\
jobs:
  lint:
    runs-on: ubuntu-latest
    timeout-minutes: {bad}
    steps:
      - run: echo ok
"""
        found = check(wf)
        assert len(found) == 1, f"expected failure for timeout-minutes: {bad!r}"
        assert found[0].startswith(".github/workflows/example.yaml:4:")
        assert "lint" in found[0]


def test_reusable_caller_with_timeout_fails():
    wf = """\
jobs:
  build-platforms:
    uses: ./.github/workflows/_build-platforms.yaml
    timeout-minutes: 60
"""
    found = check(wf)
    assert len(found) == 1
    assert "build-platforms" in found[0]
    assert "reusable workflow caller" in found[0]


def test_commented_out_runs_on_is_ignored():
    wf = """\
jobs:
  build-platforms:
    # runs-on: ubuntu-latest
    uses: ./.github/workflows/_build-platforms.yaml
"""
    assert not check(wf)


def test_release_workflow_cancel_in_progress_false_passes():
    wf = """\
name: Release
concurrency:
  group: ${{ github.workflow }}-${{ github.ref }}
  cancel-in-progress: false
jobs:
  release:
    runs-on: ubuntu-latest
    timeout-minutes: 20
    steps:
      - run: echo ok
"""
    assert not check(wf, ".github/workflows/release.yaml")


def test_release_workflow_cancel_in_progress_true_fails():
    wf = """\
name: Release
concurrency:
  group: ${{ github.workflow }}-${{ github.ref }}
  cancel-in-progress: true
jobs:
  release:
    runs-on: ubuntu-latest
    timeout-minutes: 20
    steps:
      - run: echo ok
"""
    found = check(wf, ".github/workflows/release.yaml")
    assert len(found) == 1
    assert found[0].startswith(".github/workflows/release.yaml:4:")
    assert "cancel-in-progress: false" in found[0]


def test_release_workflow_missing_concurrency_fails():
    wf = """\
name: Release
jobs:
  release:
    runs-on: ubuntu-latest
    timeout-minutes: 20
    steps:
      - run: echo ok
"""
    found = check(wf, ".github/workflows/release.yaml")
    assert len(found) == 1
    assert found[0].startswith(".github/workflows/release.yaml:1:")
    assert "concurrency" in found[0]


def test_release_workflow_missing_cancel_in_progress_fails():
    wf = """\
name: Release
concurrency:
  group: ${{ github.workflow }}-${{ github.ref }}
jobs:
  release:
    runs-on: ubuntu-latest
    timeout-minutes: 20
    steps:
      - run: echo ok
"""
    found = check(wf, ".github/workflows/release.yaml")
    assert len(found) == 1
    assert found[0].startswith(".github/workflows/release.yaml:2:")
    assert "cancel-in-progress: false" in found[0]


def test_problems_scans_directory():
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        wf_dir = root / ".github" / "workflows"
        wf_dir.mkdir(parents=True)
        (wf_dir / "bad.yaml").write_text(
            "jobs:\n  test:\n    runs-on: ubuntu-latest\n",
            encoding="utf-8",
        )
        found = workflow_hardening_check.problems(wf_dir, root)
        assert len(found) == 1
        assert found[0].startswith(".github/workflows/bad.yaml:2:")


if __name__ == "__main__":
    tests = [fn for name, fn in sorted(globals().items()) if name.startswith("test_")]
    for fn in tests:
        fn()
    print(f"{len(tests)} workflow hardening check tests passed.")
