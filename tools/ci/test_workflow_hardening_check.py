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


VALID_RELEASE_JOB = """\
jobs:
  build-platforms:
    if: (github.event_name == 'push' && startsWith(github.ref, 'refs/tags/v')) || (github.event_name == 'workflow_dispatch' && github.ref == 'refs/heads/main')
    uses: ./.github/workflows/_build-platforms.yaml
  release:
    if: (github.event_name == 'push' && startsWith(github.ref, 'refs/tags/v')) || (github.event_name == 'workflow_dispatch' && github.ref == 'refs/heads/main')
    permissions:
      contents: write
      id-token: write
      attestations: write
    runs-on: ubuntu-latest
    timeout-minutes: 20
    steps:
      - name: Sign release archives
        run: |
          minisign -S -W -s key -m ./SHA256SUMS -x ./SHA256SUMS.minisig
      - name: Update latest tag ref in place
        run: |
          gh api --method PATCH "repos/${REPO}/git/refs/tags/latest" -f sha="${SHA}" -F force=true
      - name: Attest build provenance
        uses: actions/attest-build-provenance@4d101475d8b20a2381f78447822ac1eab6504dd8 # v4.2.2
        with:
          subject-path: |
            ./*.zip
            ./SHA256SUMS
      - name: Publish
        uses: softprops/action-gh-release@88b783939ccdbabad21b9a37510aed7fad5f2e60 # v3.0.5
        with:
          files: |
            ./*.zip
            ./SHA256SUMS
            ./SHA256SUMS.minisig
      - name: Prune stale assets from latest release
        run: |
          gh api --method DELETE "repos/${REPO}/releases/assets/${asset_id}"
"""

VALID_CRASH_RELAY_WORKFLOW = """\
name: Crash relay
jobs:
  check:
    runs-on: ubuntu-latest
    timeout-minutes: 20
    steps:
      - run: echo ok
  publish:
    needs: check
    if: (github.event_name == 'push' || github.event_name == 'workflow_dispatch') && github.ref == 'refs/heads/main'
    runs-on: ubuntu-latest
    timeout-minutes: 20
    steps:
      - run: echo publish
"""


def _valid_release_workflow() -> str:
    return (
        "name: Release\n"
        "concurrency:\n"
        "  group: ${{ github.workflow }}-${{ github.ref }}\n"
        "  cancel-in-progress: false\n"
        + VALID_RELEASE_JOB
    )


def test_release_workflow_cancel_in_progress_false_passes():
    assert not check(_valid_release_workflow(), ".github/workflows/release.yaml")


def test_release_workflow_cancel_in_progress_true_fails():
    wf = _valid_release_workflow().replace(
        "cancel-in-progress: false", "cancel-in-progress: true"
    )
    found = check(wf, ".github/workflows/release.yaml")
    assert len(found) == 1
    assert found[0].startswith(".github/workflows/release.yaml:4:")
    assert "cancel-in-progress: false" in found[0]


def test_release_workflow_missing_concurrency_fails():
    wf = "name: Release\n" + VALID_RELEASE_JOB
    found = check(wf, ".github/workflows/release.yaml")
    assert len(found) == 1
    assert found[0].startswith(".github/workflows/release.yaml:1:")
    assert "concurrency" in found[0]


def test_release_workflow_missing_cancel_in_progress_fails():
    wf = (
        "name: Release\n"
        "concurrency:\n"
        "  group: ${{ github.workflow }}-${{ github.ref }}\n"
        + VALID_RELEASE_JOB
    )
    found = check(wf, ".github/workflows/release.yaml")
    assert len(found) == 1
    assert found[0].startswith(".github/workflows/release.yaml:2:")
    assert "cancel-in-progress: false" in found[0]


def test_release_workflow_missing_provenance_permissions_fails():
    wf = _valid_release_workflow().replace("      id-token: write\n", "")
    found = check(wf, ".github/workflows/release.yaml")
    assert len(found) == 1
    assert "id-token: write" in found[0]

    wf2 = _valid_release_workflow().replace("      attestations: write\n", "")
    found2 = check(wf2, ".github/workflows/release.yaml")
    assert len(found2) == 1
    assert "attestations: write" in found2[0]


def test_release_workflow_missing_attest_step_fails():
    wf = _valid_release_workflow().replace(
        "      - name: Attest build provenance\n"
        "        uses: actions/attest-build-provenance@4d101475d8b20a2381f78447822ac1eab6504dd8 # v4.2.2\n"
        "        with:\n"
        "          subject-path: |\n"
        "            ./*.zip\n"
        "            ./SHA256SUMS\n",
        "",
    )
    found = check(wf, ".github/workflows/release.yaml")
    assert len(found) == 1
    assert "attest-build-provenance" in found[0]


def test_release_workflow_kind_gated_attest_step_fails():
    wf = _valid_release_workflow().replace(
        "      - name: Attest build provenance\n",
        "      - name: Attest build provenance\n"
        "        if: needs.gen-build-version.outputs.kind == 'tagged'\n",
    )
    found = check(wf, ".github/workflows/release.yaml")
    assert len(found) == 1
    assert "both tagged and nightly" in found[0]


def test_release_workflow_missing_sha256sums_minisig_fails():
    wf_no_sign = _valid_release_workflow().replace(
        "minisign -S -W -s key -m ./SHA256SUMS -x ./SHA256SUMS.minisig",
        "minisign -S -W -s key -m ./app.zip -x ./app.zip.minisig",
    )
    found_sign = check(wf_no_sign, ".github/workflows/release.yaml")
    assert len(found_sign) == 1
    assert "SHA256SUMS.minisig" in found_sign[0]

    wf_no_publish = _valid_release_workflow().replace(
        "            ./SHA256SUMS.minisig\n", ""
    )
    found_publish = check(wf_no_publish, ".github/workflows/release.yaml")
    assert len(found_publish) == 1
    assert "SHA256SUMS.minisig" in found_publish[0]


def test_release_workflow_delete_latest_tag_or_release_fails():
    wf_del_tag = _valid_release_workflow() + (
        "      - name: Bad delete tag\n"
        "        run: gh api --method DELETE repos/${REPO}/git/refs/tags/latest\n"
    )
    found_tag = check(wf_del_tag, ".github/workflows/release.yaml")
    assert len(found_tag) == 1
    assert "refs/tags/latest" in found_tag[0]

    wf_del_release = _valid_release_workflow() + (
        "      - name: Bad delete release\n"
        "        run: gh api --method DELETE repos/${REPO}/releases/12345\n"
    )
    found_release = check(wf_del_release, ".github/workflows/release.yaml")
    assert len(found_release) == 1
    assert "delete the latest release" in found_release[0]


def test_release_workflow_missing_patch_latest_tag_fails():
    wf = _valid_release_workflow().replace(
        'gh api --method PATCH "repos/${REPO}/git/refs/tags/latest" -f sha="${SHA}" -F force=true',
        'gh api --method POST "repos/${REPO}/git/refs" -f ref="refs/tags/latest" -f sha="${SHA}"',
    )
    found = check(wf, ".github/workflows/release.yaml")
    assert len(found) == 1
    assert "PATCH" in found[0]


def test_release_workflow_missing_or_weak_dispatch_guards_fail():
    guard_line = (
        "    if: (github.event_name == 'push' && startsWith(github.ref, 'refs/tags/v')) "
        "|| (github.event_name == 'workflow_dispatch' && github.ref == 'refs/heads/main')\n"
    )
    # Remove guard from build-platforms only
    wf_no_build_guard = _valid_release_workflow().replace(guard_line, "", 1)
    found = check(wf_no_build_guard, ".github/workflows/release.yaml")
    assert len(found) == 1
    assert "build-platforms" in found[0]
    assert "if:" in found[0]

    # Remove guard from release only
    parts = _valid_release_workflow().rsplit(guard_line, 1)
    wf_no_release_guard = "".join(parts)
    found2 = check(wf_no_release_guard, ".github/workflows/release.yaml")
    assert len(found2) == 1
    assert "release" in found2[0]
    assert "if:" in found2[0]

    # Weak guard that allows workflow_dispatch on any branch
    weak_line = (
        "    if: (github.event_name == 'push' && startsWith(github.ref, 'refs/tags/v')) "
        "|| github.event_name == 'workflow_dispatch'\n"
    )
    wf_weak = _valid_release_workflow().replace(guard_line, weak_line, 1)
    found3 = check(wf_weak, ".github/workflows/release.yaml")
    assert len(found3) == 1
    assert "build-platforms" in found3[0]
    assert "refs/heads/feature/test" in found3[0]


def test_release_workflow_folded_multiline_guard_passes():
    guard_line = (
        "    if: (github.event_name == 'push' && startsWith(github.ref, 'refs/tags/v')) "
        "|| (github.event_name == 'workflow_dispatch' && github.ref == 'refs/heads/main')\n"
    )
    folded = (
        "    if: >-\n"
        "      (github.event_name == 'push' && startsWith(github.ref, 'refs/tags/v')) ||\n"
        "      (github.event_name == 'workflow_dispatch' && github.ref == 'refs/heads/main')\n"
    )
    wf = _valid_release_workflow().replace(guard_line, folded)
    assert not check(wf, ".github/workflows/release.yaml")


def test_release_workflow_gen_build_version_skipped_on_non_main_fails():
    gen_job = (
        "jobs:\n"
        "  gen-build-version:\n"
        "    if: github.ref == 'refs/heads/main'\n"
        "    runs-on: ubuntu-latest\n"
        "    timeout-minutes: 10\n"
        "    steps:\n"
        "      - run: echo ok\n"
    )
    wf = _valid_release_workflow().replace("jobs:\n", gen_job, 1)
    found = check(wf, ".github/workflows/release.yaml")
    assert len(found) == 1
    assert "gen-build-version" in found[0]


def test_crash_relay_workflow_valid_guards_pass():
    assert not check(VALID_CRASH_RELAY_WORKFLOW, ".github/workflows/crash-relay.yaml")

    distributed = VALID_CRASH_RELAY_WORKFLOW.replace(
        "(github.event_name == 'push' || github.event_name == 'workflow_dispatch') && github.ref == 'refs/heads/main'",
        "(github.event_name == 'push' && github.ref == 'refs/heads/main') || (github.event_name == 'workflow_dispatch' && github.ref == 'refs/heads/main')",
    )
    assert not check(distributed, ".github/workflows/crash-relay.yaml")


def test_crash_relay_workflow_unguarded_dispatch_fails():
    wf = VALID_CRASH_RELAY_WORKFLOW.replace(
        "(github.event_name == 'push' || github.event_name == 'workflow_dispatch') && github.ref == 'refs/heads/main'",
        "(github.event_name == 'push' && github.ref == 'refs/heads/main') || github.event_name == 'workflow_dispatch'",
    )
    found = check(wf, ".github/workflows/crash-relay.yaml")
    assert len(found) == 1
    assert "publish" in found[0]
    assert "refs/heads/feature/test" in found[0]


def test_crash_relay_workflow_missing_if_or_publish_fails():
    wf_no_if = VALID_CRASH_RELAY_WORKFLOW.replace(
        "    if: (github.event_name == 'push' || github.event_name == 'workflow_dispatch') && github.ref == 'refs/heads/main'\n",
        "",
    )
    found = check(wf_no_if, ".github/workflows/crash-relay.yaml")
    assert len(found) == 1
    assert "publish" in found[0]
    assert "if:" in found[0]

    wf_no_publish = (
        "name: Crash relay\n"
        "jobs:\n"
        "  check:\n"
        "    runs-on: ubuntu-latest\n"
        "    timeout-minutes: 20\n"
        "    steps:\n"
        "      - run: echo ok\n"
    )
    found2 = check(wf_no_publish, ".github/workflows/crash-relay.yaml")
    assert len(found2) == 1
    assert "publish" in found2[0]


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
