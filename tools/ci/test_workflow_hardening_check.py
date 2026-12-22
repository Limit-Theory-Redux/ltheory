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


def test_release_workflow_status_and_needs_guard():
    guard_line = (
        "    if: (github.event_name == 'push' && startsWith(github.ref, 'refs/tags/v')) "
        "|| (github.event_name == 'workflow_dispatch' && github.ref == 'refs/heads/main')\n"
    )
    # The release job may run after a failed build (to release without macOS)
    # and still be held to tag pushes and dispatches on main.
    status = (
        "    if: >-\n"
        "      !cancelled() && needs.gen-build-version.result == 'success'\n"
        "      && ((github.event_name == 'push' && startsWith(github.ref, 'refs/tags/v'))\n"
        "      || (github.event_name == 'workflow_dispatch' && github.ref == 'refs/heads/main'))\n"
    )
    parts = _valid_release_workflow().rsplit(guard_line, 1)
    assert not check(status.join(parts), ".github/workflows/release.yaml")

    weak = (
        "    if: >-\n"
        "      !cancelled() && needs.gen-build-version.result == 'success'\n"
        "      && (github.event_name == 'push' || github.event_name == 'workflow_dispatch')\n"
    )
    found = check(weak.join(parts), ".github/workflows/release.yaml")
    assert len(found) == 1
    assert "release" in found[0]

    # Always-true status alone is not a guard.
    found2 = check("    if: always()\n".join(parts), ".github/workflows/release.yaml")
    assert len(found2) == 1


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


def test_checkout_persist_credentials_false_passes():
    wf = """\
jobs:
  build:
    runs-on: ubuntu-latest
    timeout-minutes: 15
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
        with:
          persist-credentials: false
      - name: Checkout again
        uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
        with:
          persist-credentials: false # do not persist GITHUB_TOKEN
"""
    assert not check(wf)


def test_checkout_four_space_with_fetch_depth_passes():
    wf = """\
jobs:
    lua-typecheck:
        runs-on: ubuntu-latest
        timeout-minutes: 20
        steps:
            - name: Checkout
              uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
              with:
                  # Full-tree checks need no history; --mode changed diffs HEAD~1.
                  fetch-depth: 2
                  persist-credentials: false # inline comment
"""
    assert not check(wf)


def test_checkout_missing_with_fails():
    wf = """\
jobs:
  build:
    runs-on: ubuntu-latest
    timeout-minutes: 15
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
"""
    found = check(wf)
    assert len(found) == 1
    assert found[0].startswith(".github/workflows/example.yaml:6:")
    assert "build" in found[0]
    assert "persist-credentials: false" in found[0]


def test_checkout_with_missing_persist_credentials_fails():
    wf = """\
jobs:
    data-check:
        runs-on: ubuntu-latest
        timeout-minutes: 15
        steps:
            - name: Checkout
              uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
              with:
                  fetch-depth: 2
"""
    found = check(wf)
    assert len(found) == 1
    assert found[0].startswith(".github/workflows/example.yaml:7:")
    assert "data-check" in found[0]
    assert "persist-credentials: false" in found[0]


def test_checkout_persist_credentials_true_fails():
    wf = """\
jobs:
  publish:
    runs-on: ubuntu-latest
    timeout-minutes: 20
    steps:
      - name: Checkout
        uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
        with:
          persist-credentials: true # insecure
"""
    found = check(wf)
    assert len(found) == 1
    assert found[0].startswith(".github/workflows/example.yaml:9:")
    assert "publish" in found[0]
    assert "found 'true'" in found[0]


def _valid_crash_relay_workflow() -> str:
    return """\
name: Crash relay
jobs:
  check:
    runs-on: ubuntu-latest
    timeout-minutes: 20
    steps:
      - run: cargo test --locked
  publish:
    needs: check
    if: (github.event_name == 'push' || github.event_name == 'workflow_dispatch') && github.ref == 'refs/heads/main'
    runs-on: ubuntu-latest
    timeout-minutes: 20
    permissions:
      contents: read
      packages: write
      id-token: write
      attestations: write
    steps:
      - name: Build and push image
        id: push
        uses: docker/build-push-action@c3c9e263c25d99ce0380d002d59b67737d91b0dc # v7.4.0
        with:
          context: tools/crash-relay
          push: true
      - name: Attest build provenance
        uses: actions/attest-build-provenance@4d101475d8b20a2381f78447822ac1eab6504dd8 # v4.2.2
        with:
          subject-name: ${{ steps.meta.outputs.image }}
          subject-digest: ${{ steps.push.outputs.digest }}
          push-to-registry: true
"""


def test_crash_relay_workflow_valid_passes():
    assert not check(_valid_crash_relay_workflow(), ".github/workflows/crash-relay.yaml")

    distributed = _valid_crash_relay_workflow().replace(
        "(github.event_name == 'push' || github.event_name == 'workflow_dispatch') && github.ref == 'refs/heads/main'",
        "(github.event_name == 'push' && github.ref == 'refs/heads/main') || (github.event_name == 'workflow_dispatch' && github.ref == 'refs/heads/main')",
    )
    assert not check(distributed, ".github/workflows/crash-relay.yaml")


def test_crash_relay_workflow_unguarded_dispatch_fails():
    wf = _valid_crash_relay_workflow().replace(
        "(github.event_name == 'push' || github.event_name == 'workflow_dispatch') && github.ref == 'refs/heads/main'",
        "(github.event_name == 'push' && github.ref == 'refs/heads/main') || github.event_name == 'workflow_dispatch'",
    )
    found = check(wf, ".github/workflows/crash-relay.yaml")
    assert len(found) == 1
    assert "publish" in found[0]
    assert "refs/heads/feature/test" in found[0]


def test_crash_relay_workflow_missing_if_fails():
    wf = _valid_crash_relay_workflow().replace(
        "    if: (github.event_name == 'push' || github.event_name == 'workflow_dispatch') && github.ref == 'refs/heads/main'\n",
        "",
    )
    found = check(wf, ".github/workflows/crash-relay.yaml")
    assert len(found) == 1
    assert "publish" in found[0]
    assert "if:" in found[0]


def test_crash_relay_workflow_missing_publish_job_fails():
    wf = """\
name: Crash relay
jobs:
  check:
    runs-on: ubuntu-latest
    timeout-minutes: 20
    steps:
      - run: cargo test --locked
"""
    found = check(wf, ".github/workflows/crash-relay.yaml")
    assert len(found) == 1
    assert "publish" in found[0]


def test_crash_relay_workflow_missing_provenance_permissions_fails():
    for perm in ("packages: write", "id-token: write", "attestations: write"):
        wf = _valid_crash_relay_workflow().replace(f"      {perm}\n", "")
        found = check(wf, ".github/workflows/crash-relay.yaml")
        assert len(found) == 1, f"expected 1 error for missing {perm}, got {found}"
        assert perm in found[0]


def test_crash_relay_workflow_missing_attest_step_fails():
    wf = _valid_crash_relay_workflow().replace(
        "      - name: Attest build provenance\n"
        "        uses: actions/attest-build-provenance@4d101475d8b20a2381f78447822ac1eab6504dd8 # v4.2.2\n"
        "        with:\n"
        "          subject-name: ${{ steps.meta.outputs.image }}\n"
        "          subject-digest: ${{ steps.push.outputs.digest }}\n"
        "          push-to-registry: true\n",
        "",
    )
    found = check(wf, ".github/workflows/crash-relay.yaml")
    assert len(found) == 1
    assert "attest-build-provenance" in found[0]


def test_crash_relay_workflow_missing_subject_digest_fails():
    wf = _valid_crash_relay_workflow().replace(
        "          subject-digest: ${{ steps.push.outputs.digest }}\n", ""
    )
    found = check(wf, ".github/workflows/crash-relay.yaml")
    assert len(found) == 1
    assert "subject-digest" in found[0]

    wf_empty = _valid_crash_relay_workflow().replace(
        "          subject-digest: ${{ steps.push.outputs.digest }}\n",
        "          subject-digest:\n",
    )
    found_empty = check(wf_empty, ".github/workflows/crash-relay.yaml")
    assert len(found_empty) == 1
    assert "subject-digest" in found_empty[0]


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


def _make_lua_ratchet_repo(root: Path, ratchets: list[str]) -> None:
    tools_ci = root / "tools" / "ci"
    tools_ci.mkdir(parents=True, exist_ok=True)
    imports = "\n".join(f"import {mod}" for mod in ratchets)
    (tools_ci / "lua_check.py").write_text(
        f"import sys\n{imports}\n",
        encoding="utf-8",
    )
    for mod in ratchets:
        (tools_ci / f"{mod}.py").write_text("# ratchet\n", encoding="utf-8")
        (tools_ci / f"{mod}.json").write_text("{}\n", encoding="utf-8")


def _valid_lua_check_workflow(ratchets: list[str]) -> str:
    entries = "\n".join(
        f'            - "tools/ci/{mod}.{ext}"'
        for mod in ratchets
        for ext in ("py", "json")
    )
    return (
        "name: Lua Static Analysis\n"
        "on:\n"
        "    pull_request:\n"
        "        paths:\n"
        '            - "script/**/*.lua"\n'
        f"{entries}\n"
        "    push:\n"
        "        branches:\n"
        "            - main\n"
        "        paths:\n"
        '            - "script/**/*.lua"\n'
        f"{entries}\n"
        "jobs:\n"
        "    lua-check:\n"
        "        runs-on: ubuntu-latest\n"
        "        timeout-minutes: 10\n"
        "        steps:\n"
        "            - run: echo ok\n"
    )


def test_lua_check_ratchet_paths_valid_passes():
    ratchets = ["any_annotations", "bare_functions", "no_unknown"]
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        _make_lua_ratchet_repo(root, ratchets)
        wf = _valid_lua_check_workflow(ratchets)
        found = workflow_hardening_check.check_text(
            ".github/workflows/lua-check.yaml", wf, repo_root=root
        )
        assert not found, f"expected no errors, got {found}"


def test_lua_check_ratchet_paths_missing_pair_in_pr_or_push_fails():
    ratchets = ["any_annotations", "bare_functions"]
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        _make_lua_ratchet_repo(root, ratchets)

        # Remove bare_functions.py from pull_request.paths only
        wf_missing_pr = _valid_lua_check_workflow(ratchets).replace(
            '            - "tools/ci/bare_functions.py"\n', "", 1
        )
        found_pr = workflow_hardening_check.check_text(
            ".github/workflows/lua-check.yaml", wf_missing_pr, repo_root=root
        )
        assert len(found_pr) == 1
        assert "on.pull_request.paths" in found_pr[0]
        assert "tools/ci/bare_functions.py" in found_pr[0]

        # Remove bare_functions.json from push.paths only
        parts = _valid_lua_check_workflow(ratchets).rsplit(
            '            - "tools/ci/bare_functions.json"\n', 1
        )
        wf_missing_push = "".join(parts)
        found_push = workflow_hardening_check.check_text(
            ".github/workflows/lua-check.yaml", wf_missing_push, repo_root=root
        )
        assert len(found_push) == 1
        assert "on.push.paths" in found_push[0]
        assert "tools/ci/bare_functions.json" in found_push[0]


def test_lua_check_ratchet_paths_new_ratchet_import_fails_until_listed():
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        _make_lua_ratchet_repo(root, ["any_annotations", "future_ratchet"])
        wf = _valid_lua_check_workflow(["any_annotations"])
        found = workflow_hardening_check.check_text(
            ".github/workflows/lua-check.yaml", wf, repo_root=root
        )
        assert len(found) == 4
        assert any("on.pull_request.paths" in msg and "tools/ci/future_ratchet.py" in msg for msg in found)
        assert any("on.pull_request.paths" in msg and "tools/ci/future_ratchet.json" in msg for msg in found)
        assert any("on.push.paths" in msg and "tools/ci/future_ratchet.py" in msg for msg in found)
        assert any("on.push.paths" in msg and "tools/ci/future_ratchet.json" in msg for msg in found)


def test_lua_check_ratchet_paths_missing_paths_section_fails():
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        _make_lua_ratchet_repo(root, ["bare_functions"])
        wf = (
            "name: Lua Static Analysis\n"
            "on:\n"
            "    pull_request:\n"
            "        paths:\n"
            '            - "tools/ci/bare_functions.py"\n'
            '            - "tools/ci/bare_functions.json"\n'
            "    push:\n"
            "        branches:\n"
            "            - main\n"
            "jobs:\n"
            "    lua-check:\n"
            "        runs-on: ubuntu-latest\n"
            "        timeout-minutes: 10\n"
            "        steps:\n"
            "            - run: echo ok\n"
        )
        found = workflow_hardening_check.check_text(
            ".github/workflows/lua-check.yaml", wf, repo_root=root
        )
        assert len(found) == 1
        assert "on.push.paths" in found[0]


if __name__ == "__main__":
    tests = [fn for name, fn in sorted(globals().items()) if name.startswith("test_")]
    for fn in tests:
        fn()
    print(f"{len(tests)} workflow hardening check tests passed.")
