"""Each example intent reproduces the blueprint its retired ISO playbook made.

goals/standalone-workstation-hardening/baseline/<name>.toml was rendered from
the ISO playbooks before they were deleted (same role tasks, commit stamped
BASELINE). The blueprint an example intent generates must equal it after
removing only the intended changes:

* the installer kickstart (unattended users, generation-time disk layout)
* the workstation audit policy files and the OpenSCAP tailoring
* systemd-journal-upload disabled and the audit check timer enabled
* the oneAPI description, which no longer mentions interactive partitioning
* packages added to the components after the baseline (PACKAGES_ADDED)
* the desktop component consolidation: google-chrome and vscode were merged
  into desktop, input-remapper moved into desktop out of syncopated
  (rocky/almalinux) and gnome-desktop/cosmic-desktop (fedora), and desktop
  newly enables the input-remapper service (SERVICES_ADDED); blueprint
  package order is therefore compared as a set, not a sequence
"""
import copy
import re
import tomllib

import pytest

from intent_helpers import EXAMPLES, ROOT

BASELINE = ROOT / "goals" / "standalone-workstation-hardening" / "baseline"
HARDENING_PATHS = {
    "/etc/audit/auditd.conf", "/etc/sysconfig/syncopated-audit-warn", "/usr/local/sbin/syncopated-audit-warn",
    "/usr/local/bin/syncopated-audit-notify", "/etc/xdg/autostart/syncopated-audit-notify.desktop",
    "/etc/systemd/system/syncopated-audit-check.service", "/etc/systemd/system/syncopated-audit-check.timer",
    "/usr/local/bin/syncopated-scan", "/etc/sysconfig/syncopated-scan", "/etc/cockpit/cockpit.conf",
    "/etc/syncopated/openscap-tailoring.json",
    # Added to firstboot injection after the baseline was recorded (3e63cd25, 330dfd56),
    # plus the ansible-pull conf armed by the two-stage-firstboot defaults change.
    "/etc/profile.d/syncopated-firstboot.sh", "/etc/profile.d/syncopated-path.sh",
    "/etc/profile.d/rbenv.sh", "/usr/local/bin/syncopated-toolchains",
    "/etc/syncopated-user.conf", "/etc/syncopated-ansible-pull.conf",
}
# Component packages added after the baseline was rendered (b66940c, 9b06dc2),
# plus mpv, user-approved for the new desktop component (EPEL on EL 10).
PACKAGES_ADDED = {"python3-passlib", "pykickstart", "systemd-devel", "mpv"}
# Services the desktop consolidation newly enables.
SERVICES_ADDED = {"input-remapper"}
DESCRIPTION_CHANGES = {
    "rocky-10-2-workstation-intel-oneapi-components":
        ("Rocky Linux Workstation 10.2 (Intel oneAPI, components, interactive partitioning)",
         "Rocky Linux Workstation 10.2 (Intel oneAPI, components)"),
}


def comparable(doc, name, side):
    doc = copy.deepcopy(doc)
    cust = doc["customizations"]
    if side == "new":
        doc["packages"] = [p for p in doc["packages"] if p["name"] not in PACKAGES_ADDED]
    # Components moved packages between lists; blueprint package order is
    # cosmetic to image-builder, so compare as a set sorted by name.
    doc["packages"] = sorted(doc["packages"], key=lambda p: p["name"])
    cust["installer"].pop("kickstart", None)
    cust.get("openscap", {}).pop("tailoring", None)
    cust.get("openscap", {}).pop("json_tailoring", None)
    cust["directories"] = [d for d in cust.get("directories", []) if d["path"] != "/etc/syncopated"]
    if not cust["directories"]:
        cust.pop("directories")
    cust["files"] = [f for f in cust["files"] if f["path"] not in HARDENING_PATHS]
    for f in cust["files"]:
        if f["path"] == "/etc/syncopated-release":
            f["data"] = re.sub(r"SYNCOPATED_COMMIT=.*", "SYNCOPATED_COMMIT=*", f["data"])
        elif f["path"] == "/usr/local/bin/syncopated-firstboot":
            f["data"] = "<syncopated-firstboot>"
    services = cust.get("services", {})
    services.pop("disabled", None)
    services["enabled"] = [s for s in services.get("enabled", []) if s != "syncopated-audit-check.timer"]
    if side == "new":
        services["enabled"] = [s for s in services.get("enabled", []) if s not in SERVICES_ADDED]
    if side == "baseline" and name in DESCRIPTION_CHANGES:
        old, new = DESCRIPTION_CHANGES[name]
        assert doc["description"] == old
        doc["description"] = new
    return doc


# The Fedora 43/44 workstation examples (US-ISS-008) have no retired ISO
# playbook to be compared against: their stems are the examples without a
# baseline. Every baseline, however, must belong to an example.
PARITY_EXAMPLES = [p for p in EXAMPLES if (BASELINE / f"{p.stem}.toml").is_file()]


def test_every_baseline_has_an_example_and_extras_are_recorded():
    example_stems = {p.stem for p in EXAMPLES}
    baseline_stems = {p.stem for p in BASELINE.glob("*.toml")}
    assert baseline_stems <= example_stems
    assert sorted(example_stems - baseline_stems) == [
        "fedora-43-workstation", "fedora-43-workstation-nvidia",
        "fedora-44-workstation", "fedora-44-workstation-nvidia"]


@pytest.mark.parametrize("name", [p.stem for p in PARITY_EXAMPLES])
def test_blueprint_matches_the_retired_playbook(generated, name):
    new = comparable(generated[name].blueprint, name, "new")
    old = comparable(tomllib.loads((BASELINE / f"{name}.toml").read_text()), name, "baseline")
    assert new.keys() == old.keys()
    for key in old:
        if key == "customizations":
            for sub in old[key]:
                assert new[key].get(sub) == old[key][sub], f"customizations.{sub} differs"
            assert new[key].keys() == old[key].keys()
        else:
            assert new[key] == old[key], f"{key} differs"


@pytest.mark.parametrize("name", [p.stem for p in PARITY_EXAMPLES])
def test_appended_blocks_keep_their_order(generated, name):
    markers = re.findall(r"^# BEGIN (\S+)", generated[name].raw, re.M)
    old = re.findall(r"^# BEGIN (\S+)", (BASELINE / f"{name}.toml").read_text(), re.M)
    assert [m for m in markers if m != "syncopated-hardening"] == old
