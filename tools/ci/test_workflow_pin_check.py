"""Tests for workflow_pin_check.py: run with python3 tools/ci/test_workflow_pin_check.py"""
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import workflow_pin_check  # noqa: E402


def check(text: str, path: str = ".github/workflows/example.yaml") -> list[str]:
    return workflow_pin_check.check_text(path, text)


def test_pinned_sha_with_version_comment_passes():
    wf = "      - name: Run luacheck\n        uses: lunarmodules/luacheck@cc089e3f65acdd1ef8716cc73a3eca24a6b845e4 # v1.2.0\n"
    assert not check(wf)


def test_list_item_pinned_sha_passes():
    wf = "      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1\n"
    assert not check(wf)


def test_pinned_sha_without_comment_and_quoted_passes():
    wf = (
        "      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1\n"
        '      - uses: "actions/cache@55cc8345863c7cc4c66a329aec7e433d2d1c52a9"\n'
        "      - uses: 'actions/cache@55cc8345863c7cc4c66a329aec7e433d2d1c52a9' # v6.1.0\n"
    )
    assert not check(wf)


def test_local_relative_action_passes():
    wf = "      - uses: ./.github/actions/local-helper\n"
    assert not check(wf)


def test_docker_digest_passes_and_docker_tag_fails():
    ok = "      - uses: docker://ghcr.io/lunarmodules/luacheck@sha256:" + ("a" * 64) + "\n"
    bad = "      - uses: docker://ghcr.io/lunarmodules/luacheck:v1.2.0\n"
    assert not check(ok)
    assert len(check(bad)) == 1


def test_commented_out_unpinned_action_is_ignored():
    wf = "      # uses: lunarmodules/luacheck@v1\n"
    assert not check(wf)


def test_mutable_tag_fails_with_line_number():
    wf = "steps:\n  - name: Lint\n    uses: lunarmodules/luacheck@v1\n"
    found = check(wf)
    assert len(found) == 1
    assert found[0].startswith(".github/workflows/example.yaml:3:")
    assert "lunarmodules/luacheck@v1" in found[0]


def test_branch_ref_fails():
    found = check("      - uses: actions/checkout@main\n")
    assert len(found) == 1


def test_short_sha_fails():
    found = check("      - uses: actions/checkout@3d3c42e5aac5\n")
    assert len(found) == 1


def test_uppercase_sha_fails():
    found = check("      - uses: actions/checkout@3D3C42E5AAC5BA805825DA76410C181273BA90B1\n")
    assert len(found) == 1


def test_missing_ref_fails():
    found = check("      - uses: actions/checkout\n")
    assert len(found) == 1


def test_pinned_composite_action_under_actions_dir_passes():
    with tempfile.TemporaryDirectory() as tmpdir:
        repo = Path(tmpdir)
        workflows_dir = repo / ".github" / "workflows"
        actions_dir = repo / ".github" / "actions"
        action_dir = actions_dir / "setup-luajit"
        workflows_dir.mkdir(parents=True)
        action_dir.mkdir(parents=True)
        (action_dir / "action.yml").write_text(
            "name: Setup LuaJIT\n"
            "runs:\n"
            "  using: composite\n"
            "  steps:\n"
            "    - uses: actions/cache@55cc8345863c7cc4c66a329aec7e433d2d1c52a9 # v6.1.0\n",
            encoding="utf-8",
        )
        found = workflow_pin_check.problems(
            workflows_dir=workflows_dir,
            repo_root=repo,
            actions_dir=actions_dir,
        )
        assert not found


def test_unpinned_composite_action_under_actions_dir_fails_with_path_and_line():
    with tempfile.TemporaryDirectory() as tmpdir:
        repo = Path(tmpdir)
        workflows_dir = repo / ".github" / "workflows"
        actions_dir = repo / ".github" / "actions"
        action_dir = actions_dir / "setup-luajit"
        workflows_dir.mkdir(parents=True)
        action_dir.mkdir(parents=True)
        (action_dir / "action.yml").write_text(
            "name: Setup LuaJIT\n"
            "runs:\n"
            "  using: composite\n"
            "  steps:\n"
            "    - uses: actions/cache@v6\n",
            encoding="utf-8",
        )
        found = workflow_pin_check.problems(
            workflows_dir=workflows_dir,
            repo_root=repo,
            actions_dir=actions_dir,
        )
        assert len(found) == 1
        assert found[0].startswith(".github/actions/setup-luajit/action.yml:5:")
        assert "actions/cache@v6" in found[0]


if __name__ == "__main__":
    tests = [fn for name, fn in sorted(globals().items()) if name.startswith("test_")]
    for fn in tests:
        fn()
    print(f"{len(tests)} workflow pin check tests passed.")
