"""Tests for the release-prep / finalize / homebrew-tap scripts.

These tests exercise the *pure* parsing and rewriting helpers — the ones
that are easy to get wrong and where a regression silently corrupts a
release. The CLI-level behavior (subprocess calls into git/gh/pip) is
left to manual end-to-end validation since mocking those is brittle.
"""

from __future__ import annotations

import importlib.util
import json
import subprocess
import sys
from pathlib import Path
from types import ModuleType

import pytest

_SCRIPTS_DIR = Path(__file__).resolve().parents[2] / "scripts"


def _load(name: str, filename: str) -> ModuleType:
    """Load a hyphen-named script as an importable module under ``name``."""
    spec = importlib.util.spec_from_file_location(name, _SCRIPTS_DIR / filename)
    assert spec is not None and spec.loader is not None
    module = importlib.util.module_from_spec(spec)
    sys.modules[name] = module
    spec.loader.exec_module(module)
    return module


release_script = _load("release_script", "release.py")
release_finalize = _load("release_finalize", "release-finalize.py")
update_homebrew_tap = _load("update_homebrew_tap", "update-homebrew-tap.py")

# ---------------------------------------------------------------------------
# release.py — markdown → JSX
# ---------------------------------------------------------------------------


def test_markdown_to_jsx_plain_text() -> None:
    assert release_script._markdown_text_to_jsx("just words.") == "just words."


def test_markdown_to_jsx_backticks_become_code() -> None:
    out = release_script._markdown_text_to_jsx("Run `huske run` to start.")
    assert out == "Run <code>huske run</code> to start."


def test_markdown_to_jsx_braces_in_text_are_escaped() -> None:
    out = release_script._markdown_text_to_jsx("rule {restart: false}")
    assert out == "rule &#123;restart: false&#125;"


def test_markdown_to_jsx_braces_in_code_are_escaped_too() -> None:
    out = release_script._markdown_text_to_jsx("config: `KeepAlive={SuccessfulExit:false}`")
    assert "<code>KeepAlive=&#123;SuccessfulExit:false&#125;</code>" in out


def test_markdown_to_jsx_unclosed_backtick_is_passed_through() -> None:
    out = release_script._markdown_text_to_jsx("oops `unterminated")
    assert "`" in out  # we don't crash; we just leave the stray tick


def test_markdown_to_jsx_bold_becomes_strong() -> None:
    """Every CHANGELOG bullet opens with a bold lede; literal `**` shipped to
    the site once already (see the 0.9.1 notes) and must not again."""
    out = release_script._markdown_text_to_jsx("**Speech-gated segmentation.** Files split.")
    assert out == "<strong>Speech-gated segmentation.</strong> Files split."
    assert "*" not in out


def test_markdown_to_jsx_italic_becomes_em() -> None:
    out = release_script._markdown_text_to_jsx("it *suppresses* rather than eliminates")
    assert out == "it <em>suppresses</em> rather than eliminates"


def test_markdown_to_jsx_code_inside_bold_is_nested() -> None:
    out = release_script._markdown_text_to_jsx("**`huske devices [--json]`** lists inputs")
    assert out == "<strong><code>huske devices [--json]</code></strong> lists inputs"


def test_markdown_to_jsx_unclosed_emphasis_is_passed_through() -> None:
    assert release_script._markdown_text_to_jsx("2 * 3 = 6") == "2 * 3 = 6"
    assert release_script._markdown_text_to_jsx("**oops unterminated").startswith("*")


# ---------------------------------------------------------------------------
# release.py — CHANGELOG section → JSX items array
# ---------------------------------------------------------------------------


def test_changelog_to_jsx_items_single_section() -> None:
    body = "### Added\n\n- A new feature with `code`.\n"
    out = release_script._changelog_to_jsx_items(body)
    assert 'kind: "added"' in out
    assert "<code>code</code>" in out


def test_changelog_to_jsx_items_multiple_sections() -> None:
    body = (
        "### Added\n\n"
        "- new thing\n\n"
        "### Fixed\n\n"
        "- old bug\n"
    )
    out = release_script._changelog_to_jsx_items(body)
    assert 'kind: "added"' in out
    assert 'kind: "fixed"' in out
    # "added" must come before "fixed" — same order as the source.
    assert out.index('kind: "added"') < out.index('kind: "fixed"')


def test_changelog_to_jsx_items_continuation_lines_join() -> None:
    body = (
        "### Added\n\n"
        "- first line\n"
        "  continues here\n"
        "  and here\n"
    )
    out = release_script._changelog_to_jsx_items(body)
    assert "first line continues here and here" in out


def test_changelog_to_jsx_items_empty_dies(capsys: pytest.CaptureFixture[str]) -> None:
    with pytest.raises(SystemExit):
        release_script._changelog_to_jsx_items("### Added\n\n")
    err = capsys.readouterr().err
    assert "could not parse" in err.lower()


# ---------------------------------------------------------------------------
# release.py — file edits (against fixture files)
# ---------------------------------------------------------------------------


def _write(p: Path, contents: str) -> Path:
    p.write_text(contents, encoding="utf-8")
    return p


def test_bump_pyproject_replaces_only_the_first_version_line(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    pyproject = _write(
        tmp_path / "pyproject.toml",
        '[project]\nname = "huske"\nversion = "0.4.0"\n\n[tool.foo]\nversion = "9.9.9"\n',
    )
    monkeypatch.setattr(release_script, "PYPROJECT", pyproject)

    release_script.bump_pyproject("0.5.0")
    text = pyproject.read_text(encoding="utf-8")
    assert 'version = "0.5.0"' in text
    assert 'version = "9.9.9"' in text  # the second one (different section) survives


def test_move_changelog_unreleased_moves_body(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    changelog = _write(
        tmp_path / "CHANGELOG.md",
        "# Changelog\n\n"
        "## Unreleased\n\n"
        "### Added\n\n- a new thing\n\n"
        "## 0.4.0 - 2026-05-09\n\n"
        "### Fixed\n\n- prior fix\n",
    )
    monkeypatch.setattr(release_script, "CHANGELOG", changelog)

    body = release_script.move_changelog_unreleased("0.5.0", "2026-05-10")
    text = changelog.read_text(encoding="utf-8")

    assert text.startswith("# Changelog\n\n## Unreleased\n\n## 0.5.0 - 2026-05-10")
    assert "a new thing" in body
    # The old 0.4.0 section is still there.
    assert "## 0.4.0 - 2026-05-09" in text


def test_move_changelog_unreleased_dies_when_empty(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    changelog = _write(
        tmp_path / "CHANGELOG.md",
        "# Changelog\n\n## Unreleased\n\n## 0.4.0 - 2026-05-09\n\n- prior\n",
    )
    monkeypatch.setattr(release_script, "CHANGELOG", changelog)
    with pytest.raises(SystemExit):
        release_script.move_changelog_unreleased("0.5.0", "2026-05-10")


def test_update_version_js_patches_single_global(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    vjs = _write(
        tmp_path / "version.js",
        'window.HUSKE_VERSION = "0.4.0";\nwindow.HUSKE_PYTHONS = ["3.11"];\n',
    )
    monkeypatch.setattr(release_script, "WEBSITE_VERSION_JS", vjs)
    release_script.update_version_js("0.5.0")
    text = vjs.read_text(encoding="utf-8")
    assert 'window.HUSKE_VERSION = "0.5.0";' in text
    assert "0.4.0" not in text
    # The unrelated supported-Python line is left untouched.
    assert 'window.HUSKE_PYTHONS = ["3.11"];' in text


def test_update_readme_pin_bumps_install_tag(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    readme = _write(
        tmp_path / "README.md",
        'uv tool install "git+https://github.com/tiagomoraes/huske.git@v0.4.0"\n',
    )
    monkeypatch.setattr(release_script, "README", readme)
    release_script.update_readme_pin("0.5.0")
    text = readme.read_text(encoding="utf-8")
    assert "huske.git@v0.5.0" in text
    assert "v0.4.0" not in text


def _seed_website(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> Path:
    """Create a minimal website/ tree and point the release module at it."""
    web = tmp_path / "website"
    (web / "docs").mkdir(parents=True)
    monkeypatch.setattr(release_script, "WEBSITE_DIR", web)
    monkeypatch.setattr(release_script, "WEBSITE_SECTIONS", web / "components-sections.jsx")
    monkeypatch.setattr(release_script, "README", tmp_path / "README.md")
    return web


def test_scan_stale_website_versions_clean_site_passes(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    web = _seed_website(tmp_path, monkeypatch)
    (web / "version.js").write_text('window.HUSKE_VERSION = "0.5.0";\n', encoding="utf-8")
    (web / "components-hero.jsx").write_text("<span>v{HUSKE_VERSION}</span>\n", encoding="utf-8")
    (web / "components-shell.jsx").write_text("huske v{HUSKE_VERSION}\n", encoding="utf-8")
    (web / "components-docs.jsx").write_text('{HUSKE_PYTHONS.join(" / ")}\n', encoding="utf-8")
    (web / "index.html").write_text("<html></html>\n", encoding="utf-8")
    (web / "docs" / "index.html").write_text("<html></html>\n", encoding="utf-8")
    (web / "components-sections.jsx").write_text(
        'const MCP = "127.0.0.1:7641";\n'
        "const RELEASES = [\n"
        '  { ver: "0.5.0", tag: "latest" },\n'
        '  { ver: "0.4.0" },\n'
        "];\n",
        encoding="utf-8",
    )
    assert release_script.scan_stale_website_versions("0.5.0") == []


def test_scan_stale_website_versions_flags_previous_version_outside_releases(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    web = _seed_website(tmp_path, monkeypatch)
    (web / "version.js").write_text('window.HUSKE_VERSION = "0.5.0";\n', encoding="utf-8")
    # A component still hardcodes the PREVIOUS version outside RELEASES -> flagged.
    (web / "components-hero.jsx").write_text(
        '<span className="name">huske 0.4.0</span>\n', encoding="utf-8"
    )
    (web / "components-shell.jsx").write_text("huske v{HUSKE_VERSION}\n", encoding="utf-8")
    (web / "components-docs.jsx").write_text('{HUSKE_PYTHONS.join(" / ")}\n', encoding="utf-8")
    # A React CDN pin: looks version-ish, must NEVER be flagged.
    (web / "index.html").write_text(
        '<script src="https://unpkg.com/react@18.3.1/react.js"></script>\n', encoding="utf-8"
    )
    (web / "components-sections.jsx").write_text(
        'const MCP = "127.0.0.1:7641";\n'  # IPv4 -> never a version
        "<p>Semantic versioning after 0.1.0.</p>\n"  # policy prose -> not the prev version
        "const RELEASES = [\n"
        '  { ver: "0.5.0", tag: "latest" },\n'
        '  { ver: "0.4.0" },\n'  # historical previous -> allowed
        "];\n",
        encoding="utf-8",
    )
    problems = release_script.scan_stale_website_versions("0.5.0", prev_version="0.4.0")
    joined = "\n".join(problems)
    assert "components-hero.jsx" in joined and "previous version 0.4.0" in joined
    # The historical RELEASES 0.4.0, the CDN pin, the IPv4 literal, and the
    # 0.1.0 version-policy prose are all left alone — searching for the specific
    # previous version is what keeps those out.
    assert "components-sections.jsx" not in joined
    assert "index.html" not in joined
    assert "18.3.1" not in joined


def test_scan_stale_website_versions_flags_outdated_latest_release(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    web = _seed_website(tmp_path, monkeypatch)
    (web / "version.js").write_text('window.HUSKE_VERSION = "0.5.0";\n', encoding="utf-8")
    (web / "components-hero.jsx").write_text("v{HUSKE_VERSION}\n", encoding="utf-8")
    (web / "components-shell.jsx").write_text("v{HUSKE_VERSION}\n", encoding="utf-8")
    (web / "components-docs.jsx").write_text("ok\n", encoding="utf-8")
    # version.js is current, but nobody added the new RELEASES entry.
    (web / "components-sections.jsx").write_text(
        "const RELEASES = [\n  { ver: \"0.4.0\", tag: \"latest\" },\n];\n",
        encoding="utf-8",
    )
    problems = release_script.scan_stale_website_versions("0.5.0")
    assert any("newest RELEASES entry" in p for p in problems)


def test_update_sections_releases_inserts_new_entry_and_demotes_latest(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    sections = _write(
        tmp_path / "sections.jsx",
        "const RELEASES = [\n"
        '  {\n    ver: "0.4.0", date: "2026-05-09", tag: "latest",\n'
        '    items: [],\n  },\n'
        "];\n",
    )
    monkeypatch.setattr(release_script, "WEBSITE_SECTIONS", sections)
    body = "### Added\n\n- a feature\n"
    release_script.update_sections_releases("0.5.0", "2026-05-10", body)
    text = sections.read_text(encoding="utf-8")

    # New entry exists, marked latest.
    assert 'ver: "0.5.0"' in text
    assert text.find('ver: "0.5.0"') < text.find('ver: "0.4.0"')
    # tag: "latest" appears exactly once and on the new entry.
    assert text.count('tag: "latest"') == 1
    assert text.find('tag: "latest"') < text.find('ver: "0.4.0"')


# ---------------------------------------------------------------------------
# release_finalize.py — CHANGELOG section extraction
# ---------------------------------------------------------------------------


def test_extract_changelog_section_finds_target_version(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    changelog = _write(
        tmp_path / "CHANGELOG.md",
        "# Changelog\n\n"
        "## Unreleased\n\n"
        "## 0.5.0 - 2026-05-09\n\n"
        "### Added\n\n- new thing\n\n"
        "## 0.4.0 - 2026-05-08\n\n- old\n",
    )
    monkeypatch.setattr(release_finalize, "CHANGELOG", changelog)
    body = release_finalize.extract_changelog_section("0.5.0")
    assert "new thing" in body
    assert "old" not in body


def test_extract_changelog_section_missing_dies(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    changelog = _write(
        tmp_path / "CHANGELOG.md",
        "# Changelog\n\n## Unreleased\n\n## 0.4.0 - 2026-05-08\n\n- old\n",
    )
    monkeypatch.setattr(release_finalize, "CHANGELOG", changelog)
    with pytest.raises(SystemExit):
        release_finalize.extract_changelog_section("0.5.0")


# ---------------------------------------------------------------------------
# update_homebrew_tap.py — rewrite_formula
# ---------------------------------------------------------------------------


_SAMPLE_FORMULA = '''class Huske < Formula
  desc "Whatever"
  homepage "https://example.com"
  url "https://files.pythonhosted.org/packages/aa/bb/cc/huske-0.4.0.tar.gz"
  sha256 "0000000000000000000000000000000000000000000000000000000000000000"
  license "MIT"

  resource "numpy" do
    url "https://files.pythonhosted.org/old/numpy-2.0.0.whl"
    sha256 "1111111111111111111111111111111111111111111111111111111111111111"
  end

  resource "Pygments" do
    url "https://files.pythonhosted.org/old/pygments-2.0.0.whl"
    sha256 "2222222222222222222222222222222222222222222222222222222222222222"
  end

  def install
  end
end
'''


def test_rewrite_formula_updates_url_sha_and_resources() -> None:
    pip_pkgs = {
        "numpy": (
            "https://files.pythonhosted.org/new/numpy-2.4.4.whl",
            "a" * 64,
        ),
        "pygments": (
            "https://files.pythonhosted.org/new/pygments-2.20.0.whl",
            "b" * 64,
        ),
    }
    new_text, added, removed = update_homebrew_tap.rewrite_formula(
        _SAMPLE_FORMULA,
        new_sdist_url="https://files.pythonhosted.org/9e/3b/.../huske-0.5.0.tar.gz",
        new_sdist_sha="c" * 64,
        pip_pkgs=pip_pkgs,
    )
    assert "huske-0.5.0.tar.gz" in new_text
    assert "c" * 64 in new_text
    assert "numpy-2.4.4.whl" in new_text
    assert "pygments-2.20.0.whl" in new_text
    assert "a" * 64 in new_text
    assert "b" * 64 in new_text
    # Old sha values gone.
    assert "1" * 64 not in new_text
    assert "2" * 64 not in new_text
    # Old huske sha gone.
    assert "0" * 64 not in new_text
    assert added == []
    assert removed == []


def test_rewrite_formula_reports_added_and_removed() -> None:
    pip_pkgs = {
        "numpy": (
            "https://files.pythonhosted.org/new/numpy-2.4.4.whl",
            "a" * 64,
        ),
        "newdep": (
            "https://files.pythonhosted.org/new/newdep-1.0.0.whl",
            "d" * 64,
        ),
        # pygments missing — should be reported as "removed" in formula.
    }
    new_text, added, removed = update_homebrew_tap.rewrite_formula(
        _SAMPLE_FORMULA,
        new_sdist_url="https://files.pythonhosted.org/9e/3b/.../huske-0.5.0.tar.gz",
        new_sdist_sha="c" * 64,
        pip_pkgs=pip_pkgs,
    )
    assert "newdep" in added
    assert "pygments" in removed
    # numpy was updated, pygments left untouched (not in pip report).
    assert "numpy-2.4.4.whl" in new_text
    assert "pygments-2.0.0.whl" in new_text  # unchanged because not in pip_pkgs


def test_rewrite_formula_preserves_unrelated_content() -> None:
    pip_pkgs = {
        "numpy": ("https://example.com/numpy-2.4.4.whl", "a" * 64),
        "pygments": ("https://example.com/pygments-2.20.0.whl", "b" * 64),
    }
    new_text, _, _ = update_homebrew_tap.rewrite_formula(
        _SAMPLE_FORMULA,
        new_sdist_url="https://example.com/huske-0.5.0.tar.gz",
        new_sdist_sha="c" * 64,
        pip_pkgs=pip_pkgs,
    )
    assert "class Huske < Formula" in new_text
    assert 'desc "Whatever"' in new_text
    assert "def install" in new_text
    assert "end\nend\n" in new_text


_MLX_FORMULA = '''  resource "mlx" do
    url "https://files.pythonhosted.org/a/mlx-0.32.4-cp313-cp313-macosx_26_0_arm64.whl"
    sha256 "1111111111111111111111111111111111111111111111111111111111111111"
  end

  resource "pyobjc-core" do
    url "https://files.pythonhosted.org/b/pyobjc_core-13.0-cp313-cp313-macosx_10_13_universal2.whl"
    sha256 "2222222222222222222222222222222222222222222222222222222222222222"
  end
'''


def test_platform_tags_keep_the_formula_macos_wheel() -> None:
    """pip picks the wheel for the Mac it runs on. On macOS 27 it chose mlx's
    macosx_27_0 wheel, which would break installs on macOS 26 (v0.15.3)."""
    pip_pkgs = {
        "mlx": ("https://files.pythonhosted.org/c/mlx-0.32.5-cp313-cp313-macosx_27_0_arm64.whl", "a" * 64),
        "pyobjc-core": (
            "https://files.pythonhosted.org/d/pyobjc_core-13.1-cp313-cp313-macosx_10_13_universal2.whl",
            "b" * 64,
        ),
    }
    asked: list[tuple[str, str]] = []

    def lookup(name: str, filename: str) -> tuple[str, str] | None:
        asked.append((name, filename))
        return (f"https://files.pythonhosted.org/e/{filename}", "c" * 64)

    pinned, notes = update_homebrew_tap.keep_formula_platform_tags(_MLX_FORMULA, pip_pkgs, lookup)

    assert pinned["mlx"] == (
        "https://files.pythonhosted.org/e/mlx-0.32.5-cp313-cp313-macosx_26_0_arm64.whl",
        "c" * 64,
    )
    assert pinned["pyobjc-core"] == pip_pkgs["pyobjc-core"]  # same tag: untouched
    assert asked == [("mlx", "mlx-0.32.5-cp313-cp313-macosx_26_0_arm64.whl")]
    assert any("macosx_26_0" in n for n in notes)


def test_platform_tags_fall_back_to_pip_when_the_wheel_is_gone() -> None:
    pip_pkgs = {
        "mlx": ("https://files.pythonhosted.org/c/mlx-0.33.0-cp313-cp313-macosx_27_0_arm64.whl", "a" * 64),
    }
    pinned, notes = update_homebrew_tap.keep_formula_platform_tags(
        _MLX_FORMULA, pip_pkgs, lambda name, filename: None
    )
    assert pinned["mlx"] == pip_pkgs["mlx"]
    assert any("WARN" in n and "macosx_26_0" in n for n in notes)


def test_normalize_handles_underscores_and_case() -> None:
    assert update_homebrew_tap.normalize("Pyobjc_Core") == "pyobjc-core"
    assert update_homebrew_tap.normalize("PyYAML") == "pyyaml"


# ---------------------------------------------------------------------------
# update_homebrew_tap.py — pip resolve retry
#
# This script runs minutes after the release publishes, and PyPI's JSON API,
# simple index and file CDN go live at different times. A first-attempt failure
# is usually propagation, not breakage — observed for real on v0.11.1.
# ---------------------------------------------------------------------------


def _fake_report(tmp_path: Path) -> str:
    return json.dumps(
        {
            "install": [
                {
                    "metadata": {"name": "huske"},
                    "download_info": {
                        "url": "https://example.invalid/huske-9.9.9.tar.gz",
                        "archive_info": {"hashes": {"sha256": "abc123"}},
                    },
                }
            ]
        }
    )


def test_pip_report_retries_then_succeeds(
    monkeypatch: pytest.MonkeyPatch, tmp_path: Path
) -> None:
    calls: list[int] = []

    def flaky_run(*args: str, **kwargs: object) -> None:
        calls.append(1)
        report_path = Path(args[args.index("--report") + 1])
        if len(calls) < 3:
            raise subprocess.CalledProcessError(1, list(args))
        report_path.write_text(_fake_report(tmp_path))

    monkeypatch.setattr(update_homebrew_tap, "run", flaky_run)
    monkeypatch.setattr(update_homebrew_tap.time, "sleep", lambda _s: None)

    pkgs = update_homebrew_tap.generate_pip_report("9.9.9")

    assert len(calls) == 3, "should retry until it resolves"
    assert pkgs["huske"] == ("https://example.invalid/huske-9.9.9.tar.gz", "abc123")


def test_pip_report_gives_up_with_a_propagation_hint(
    monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture[str]
) -> None:
    """It must terminate — and say why, since the usual cause is a timing race."""
    calls: list[int] = []

    def always_fails(*args: str, **kwargs: object) -> None:
        calls.append(1)
        raise subprocess.CalledProcessError(1, list(args))

    monkeypatch.setattr(update_homebrew_tap, "run", always_fails)
    monkeypatch.setattr(update_homebrew_tap.time, "sleep", lambda _s: None)

    with pytest.raises(SystemExit):
        update_homebrew_tap.generate_pip_report("9.9.9")

    assert len(calls) == update_homebrew_tap._PIP_REPORT_ATTEMPTS
    assert "propagating" in capsys.readouterr().out


# ---------------------------------------------------------------------------
# release.py — a tag-like placeholder must not reach the site's JSX
# ---------------------------------------------------------------------------


def test_markdown_to_jsx_escapes_angle_brackets() -> None:
    out = release_script._markdown_text_to_jsx("Use `huske run <name>` or <other>.")
    assert out == "Use <code>huske run &lt;name&gt;</code> or &lt;other&gt;."


# ---------------------------------------------------------------------------
# update-homebrew-tap.py — the resource list follows pip
# ---------------------------------------------------------------------------

_FORMULA = """class Huske < Formula
  resource "PyYAML" do
    url "https://example.invalid/pyyaml.whl"
    sha256 "aaa"
  end

  resource "old_dep" do
    url "https://example.invalid/old.whl"
    sha256 "bbb"
  end

  def install
  end
end
"""


def test_sync_resources_drops_and_adds_blocks() -> None:
    packages = {"new-dep": ("https://example.invalid/new.whl", "ccc")}
    text = update_homebrew_tap.sync_resources(_FORMULA, ["new-dep"], ["old-dep"], packages)
    assert "old_dep" not in text
    assert [r.name for r in update_homebrew_tap.parse_formula_resources(text)] == [
        "PyYAML",
        "new-dep",
    ]
    assert text.index('resource "new-dep"') < text.index("def install")


# ---------------------------------------------------------------------------
# ship.py — which checks still stand in the way
# ---------------------------------------------------------------------------

ship = _load("ship_script", "ship.py")


def _check(name: str, conclusion: str, status: str = "COMPLETED") -> dict[str, str]:
    return {"name": name, "status": status, "conclusion": conclusion, "detailsUrl": "u"}


def test_check_state_forgives_a_name_that_also_passed() -> None:
    pending, failed = ship.check_state(
        [_check("Python 3.13", "CANCELLED"), _check("Python 3.13", "SUCCESS")]
    )
    assert (pending, failed) == ([], [])


def test_check_state_reports_running_and_failed_checks() -> None:
    pending, failed = ship.check_state(
        [_check("swift", "", status="QUEUED"), _check("lint", "FAILURE")]
    )
    assert pending == ["swift"]
    assert [c["name"] for c in failed] == ["lint"]


def test_run_id_of_a_check_url() -> None:
    assert ship.run_id_of("https://github.com/o/r/actions/runs/123/job/4") == "123"
    assert ship.run_id_of(None) is None


# ---------------------------------------------------------------------------
# ios/scripts/submit-app-store.py — against a stand-in App Store Connect
# ---------------------------------------------------------------------------


def _load_submit() -> ModuleType:
    path = _SCRIPTS_DIR.parent / "ios" / "scripts" / "submit-app-store.py"
    spec = importlib.util.spec_from_file_location("submit_app_store", path)
    assert spec is not None and spec.loader is not None
    module = importlib.util.module_from_spec(spec)
    sys.modules["submit_app_store"] = module
    spec.loader.exec_module(module)
    return module


submit_app_store = _load_submit()


class _FakeStore:
    """Enough of App Store Connect to walk the submission through its states."""

    dry_run = False

    def __init__(self, versions: dict[str, str], attached: str = "") -> None:
        self.versions = [
            {"id": f"v-{name}", "attributes": {"versionString": name, "appStoreState": state}}
            for name, state in versions.items()
        ]
        self.attached = attached
        self.writes: list[tuple[str, str]] = []

    def call(self, method, path, body=None, query=None):  # type: ignore[no-untyped-def]
        if method == "GET":
            if path.endswith("/appStoreVersions"):
                return {"data": self.versions}
            if path == "/v1/builds":
                return {"data": [{"id": "build-2", "attributes": {"processingState": "VALID"}}]}
            if path.endswith("/build"):
                return {"data": {"id": self.attached} if self.attached else None}
            if path.endswith("/appStoreVersionLocalizations"):
                return {"data": [{"id": "loc", "attributes": {"locale": "en-US"}}]}
            states = query["filter[state]"]
            return {"data": [{"id": "old-sub"}] if "IN_REVIEW" in states else []}
        self.writes.append((method, path))
        if path == "/v1/reviewSubmissions/old-sub":
            for version in self.versions:
                if version["attributes"]["appStoreState"] == "WAITING_FOR_REVIEW":
                    version["attributes"]["appStoreState"] = "DEVELOPER_REJECTED"
        return {"data": {"id": "new", "attributes": {}}}


def _submit(store: _FakeStore, version: str = "0.20.0") -> list[tuple[str, str]]:
    submit_app_store.run(store, version, "1.2", {"whatsNew": "x"}, 0)
    return store.writes


def test_submission_creates_and_submits_a_new_version() -> None:
    writes = _submit(_FakeStore({"0.19.0": "READY_FOR_SALE"}))
    assert writes == [
        ("POST", "/v1/appStoreVersions"),
        ("PATCH", "/v1/appStoreVersions/new"),
        ("PATCH", "/v1/appStoreVersionLocalizations/loc"),
        ("PATCH", "/v1/appStoreVersions/new/relationships/build"),
        ("POST", "/v1/reviewSubmissions"),
        ("POST", "/v1/reviewSubmissionItems"),
        ("PATCH", "/v1/reviewSubmissions/new"),
    ]


def test_submission_releases_an_approved_version_first() -> None:
    writes = _submit(_FakeStore({"0.19.0": "PENDING_DEVELOPER_RELEASE"}))
    assert writes[:2] == [
        ("POST", "/v1/appStoreVersionReleaseRequests"),
        ("POST", "/v1/appStoreVersions"),
    ]


def test_submission_supersedes_the_version_still_in_review() -> None:
    writes = _submit(_FakeStore({"0.19.0": "WAITING_FOR_REVIEW"}))
    assert writes[:2] == [
        ("PATCH", "/v1/reviewSubmissions/old-sub"),
        ("PATCH", "/v1/appStoreVersions/v-0.19.0"),  # renamed, not created
    ]
    assert ("POST", "/v1/appStoreVersions") not in writes


def test_submission_keeps_a_build_already_in_review() -> None:
    store = _FakeStore({"0.20.0": "IN_REVIEW"}, attached="build-2")
    assert _submit(store) == [("PATCH", "/v1/appStoreVersions/v-0.20.0")]


def test_submission_leaves_a_released_version_alone() -> None:
    assert _submit(_FakeStore({"0.20.0": "READY_FOR_SALE"})) == []


def test_listing_names_the_versions_own_notes_or_says_it_has_none() -> None:
    text = submit_app_store.LISTING.read_text(encoding="utf-8")
    assert "A new look" in submit_app_store.listing_fields(text, "0.19.0")["whatsNew"]
    fallback = submit_app_store.listing_fields(text, "9.9.9")
    assert fallback["whatsNew"] == "Improvements and fixes, in step with Huske for Mac 9.9.9."
    assert fallback["keywords"].startswith("transcribe,")
    assert fallback["promotionalText"].startswith("Record on your iPhone")
