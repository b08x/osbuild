"""Repository hygiene tests that are not about one component.

Every script in roles/osbuild/files/scripts/ is shipped into hardened
images and must have a BATS file in roles/osbuild/tests/hardening/
covering it. The bats name drops the syncopated- prefix and the .sh
suffix: syncopated-audit-warn.sh -> audit-warn.bats.
"""
from pathlib import Path

import pytest

ROLE = Path(__file__).resolve().parent.parent / "roles" / "osbuild"


@pytest.mark.parametrize("script", sorted((ROLE / "files" / "scripts").glob("*.sh")),
                         ids=lambda p: p.name)
def test_every_script_has_a_hardening_bats_file(script):
    bats = ROLE / "tests" / "hardening" / (script.stem.removeprefix("syncopated-") + ".bats")
    assert bats.is_file(), f"no BATS tests for {script.name}: expected {bats}"
