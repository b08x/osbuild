"""Component fragments must be named by their .yml files.

Every `fragment:` value in a components/*.yml file names a TOML fragment
in the same directory that blueprint-components.toml.j2 appends verbatim
to the blueprint. A fragment without a naming .yml file is dead weight;
a `fragment:` value without a file breaks the blueprint render.

The test walks every roles/osbuild/files/<distro>/<major>/<arch>/components/
directory, so a new target or component is covered without a code change.
"""
from pathlib import Path

import pytest
import yaml

COMPONENTS_GLOB = "roles/osbuild/files/*/*/*/components"


def components_dirs():
    root = Path(__file__).resolve().parent.parent
    return sorted(p for p in (root / "roles/osbuild/files").glob("*/*/*/components") if p.is_dir())


def fragments_of(distro_dir):
    """[(yml name, fragment basename)] for every `fragment:` in one components dir."""
    pairs = []
    for yml in distro_dir.glob("*.yml"):
        data = yaml.safe_load(yml.read_text())
        fragment = data.get("fragment") if isinstance(data, dict) else None
        if fragment is not None:
            pairs.append((yml.name, fragment))
    return pairs


@pytest.mark.parametrize("distro_dir", components_dirs(), ids=lambda p: "/".join(p.parts[-4:-1]))
def test_every_fragment_is_named_by_a_yml_file(distro_dir):
    on_disk = {p.name for p in distro_dir.glob("*.toml")}
    named = {fragment for _, fragment in fragments_of(distro_dir)}
    orphans = on_disk - named
    assert not orphans, f"fragment files with no naming .yml file: {sorted(orphans)}"


@pytest.mark.parametrize("distro_dir", components_dirs(), ids=lambda p: "/".join(p.parts[-4:-1]))
def test_every_fragment_value_names_an_existing_file(distro_dir):
    on_disk = {p.name for p in distro_dir.glob("*.toml")}
    for yml_name, fragment in fragments_of(distro_dir):
        assert fragment in on_disk, f"{yml_name}: fragment {fragment!r} does not exist"
