"""Tests for resource_check.py: run with python3 -m pytest tools/ci/test_resource_check.py"""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import resource_check  # noqa: E402

FILES = [
    "res/shader/vertex/billboard/axis_draw.glsl",
    "res/shader/fragment/effect/beam_draw.glsl",
    "res/shader/include/math.glsl",
    "res/tex2d/poi-icon/planet-Rocky.png",
    "res/tex2d/rock.jpg",
    "res/font/Exo2Bold.ttf",
    "res/ui/dropdown.png",
]


def check(path, text, files=FILES):
    return resource_check.problems(files + [path], read=lambda other: text if other == path else "")


def test_shader_pair_that_exists_passes():
    assert not check("script/A.lua", 'local s = Cache.Shader("billboard/axis_draw", "effect/beam_draw")')


def test_missing_vertex_shader_is_reported_with_its_line():
    found = check("script/A.lua", '\nlocal s = Cache.Shader("billboard/beam_draw", "effect/beam_draw")')
    assert len(found) == 1
    assert found[0].startswith("script/A.lua:2: shader 'vertex/billboard/beam_draw' is not in the repository")


def test_missing_fragment_shader_is_reported():
    found = check("script/A.lua", "Cache.Shader('billboard/axis_draw', 'effect/nope')")
    assert len(found) == 1 and "fragment/effect/nope" in found[0]


def test_literal_side_is_checked_beside_a_variable():
    assert check("script/A.lua", "Cache.Shader('nope', self.name)")
    assert check("script/A.lua", "Cache.Shader(vs, 'nope')")
    assert not check("script/A.lua", "Cache.Shader(vs, fs)")


def test_name_built_at_run_time_is_skipped():
    assert not check("script/A.lua", 'Tex2D.Load("poi-icon/" .. kind)')


def test_commented_out_call_is_skipped():
    assert not check("script/A.lua", "    -- Cache.Texture('gone')")


def test_texture_and_font_resolve_by_extension():
    assert not check("script/A.lua", "Cache.Texture('rock', true)\nCache.Font('Exo2Bold', 14)")
    assert check("script/A.lua", "Tex2D.Load('null')")
    assert check("script/A.lua", "Font.Load('NoSuchFont', 12)")


def test_name_that_is_a_path_counts():
    assert not check("script/A.lua", 'Tex2D.Load("./res/ui/dropdown.png")')


def test_wrong_case_is_reported_as_such():
    found = check("script/A.lua", "Cache.Texture('poi-icon/planet-rocky')")
    assert len(found) == 1 and "the case differs" in found[0] and "planet-Rocky.png" in found[0]


def test_shader_include_is_checked():
    assert not check("res/shader/fragment/a.glsl", "#include math\nvoid main() {}")
    found = check("res/shader/fragment/a.glsl", "#include nope")
    assert len(found) == 1 and "include/nope" in found[0]


def test_lua_outside_the_script_folders_is_left_alone():
    assert not check("tools/thing.lua", "Cache.Texture('gone')")


def test_files_differing_by_case_collide():
    found = resource_check.case_collisions(["res/a/planet-Rocky.png", "res/a/planet-rocky.png", "res/a/x.png"])
    assert len(found) == 1 and "planet-Rocky.png" in found[0] and "planet-rocky.png" in found[0]


def test_folder_spelled_two_ways_is_reported_once():
    found = resource_check.case_collisions(["res/Icons/a.png", "res/icons/a.png", "res/icons/b.png"])
    assert len(found) == 1 and "res/Icons and res/icons" in found[0]


def test_distinct_paths_do_not_collide():
    assert not resource_check.case_collisions(FILES)


if __name__ == "__main__":
    tests = [fn for name, fn in sorted(globals().items()) if name.startswith("test_")]
    for fn in tests:
        fn()
    print(f"{len(tests)} resource check tests passed.")
