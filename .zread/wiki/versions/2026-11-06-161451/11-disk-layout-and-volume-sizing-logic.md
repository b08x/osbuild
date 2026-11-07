This page explains the generation-time disk layout computation system that determines logical volume sizes for the OSBuild installer kickstart. The system calculates fixed MiB sizes for all volumes based on the declared disk size, ensuring predictable partitioning during installation while maintaining flexibility for larger disks.

## Architectural Overview

The disk layout system follows a **three-phase allocation model** inspired by Anaconda's default partitioning and systemd-repart. The process is implemented in the [`syncopated_disk_layout`](roles/osbuild/filter_plugins/disk_layout.py#L140-L156) filter plugin and is invoked during playbook execution via [`tasks/disk_layout.yml`](roles/osbuild/tasks/disk_layout.yml#L20-L50).

```mermaid
graph TD
    A[Declared Disk Size] --> B[Compute Usable Space]
    B --> C[Calculate Reserve]
    C --> D[Allocate Minimums]
    D --> E[Distribute Remaining Space]
    E --> F[Generate Kickstart Volumes]
    F --> G[Installer %pre Script]
    G --> H[Final Partition Layout]
```

**Core Principle**: Volume sizes are computed at **generation time** (when the blueprint is prepared) rather than install time. The installer's `%pre` script only selects the target disk and handles surplus space for larger-than-declared disks by allocating the excess to `/home`.

Sources: [disk_layout.py](roles/osbuild/filter_plugins/disk_layout.py#L1-L30)

---

## Layout Types and Selection

The system supports **two distinct layout types**, selected automatically based on the hardening profile:

| Layout | Hardening Profile | Use Case | Key Characteristics |
|--------|-------------------|----------|---------------------|
| **simple** | `none` | General-purpose workstations | Flexible `/`, `/usr`, `/var`, `/home` with proportional allocation |
| **compliant** | `cis-l2-workstation`, `pci-dss`, `hipaa` | Security-hardened systems | Fixed critical volumes, separate `/var/tmp`, `/var/log`, `/var/log/audit` with strict mount options |

**Selection Logic**:
```python
_layout = "simple" if osbuild_hardening == "none" else "compliant"
```

Sources: [disk_layout.yml#L22](roles/osbuild/tasks/disk_layout.yml#L22)

---

## Allocation Algorithm

The [`allocate()`](roles/osbuild/filter_plugins/disk_layout.py#L33-L58) function implements the core distribution logic:

### Phase 1: Usable Space Calculation
```python
usable = size_gib * MIB_PER_GIB - BUFFER_MIB  # BUFFER_MIB = 4096 (4 GiB)
```
The 4 GiB buffer accounts for:
- `/boot` partition (2 GiB)
- EFI partition
- LVM metadata overhead

### Phase 2: Reserve Allocation
```python
reserve = min(usable * reserve_percent // 100, reserve_max_gib * MIB_PER_GIB)
```
- **Purpose**: Unassigned space in `vg00` that allows full volumes to be grown later using `lvextend -r`
- **Default**: 8% of usable space, capped at 64 GiB (`reserve_max_gib`)
- **Rationale**: XFS cannot shrink; prefer maxima that are too small (grow later)

### Phase 3: Minimum Allocation
Each volume receives its minimum size. If the sum of minimums exceeds the pool (usable - reserve), allocation fails.

### Phase 4: Proportional Distribution
Remaining space is distributed proportionally based on **weight values** until volumes reach their maximum sizes:
```python
for v in open_vols:
    add = min(left * v["weight"] // total_weight, v["max"] - size[v["name"]])
    size[v["name"]] += add
```

**Key Properties**:
- Volumes with higher weights receive more of the remaining space
- Once a volume reaches its maximum, it stops receiving additional space
- Any space that cannot be allocated (due to maxima) remains unassigned

Sources: [disk_layout.py#L33-L58](roles/osbuild/filter_plugins/disk_layout.py#L33-L58)

---

## Simple Layout Configuration

The simple layout targets general-purpose workstations without hardening requirements.

### Volume Definitions
| Mount Point | Minimum | Maximum | Weight | Purpose |
|-------------|---------|---------|--------|---------|
| `/` | 20 GiB | 64 GiB | 1 | Root filesystem |
| `/usr` | 30 GiB | 110 GiB | 3 | User binaries and libraries |
| `/var` | 30 GiB | 110 GiB | 3 | Variable data |
| `/home` | 20 GiB | Unlimited | 5 | User home directories |

**Special Behavior**:
- `/home` is **optional**: If the disk is too small to accommodate all minimums including `/home`, it becomes a directory on `/` instead of a separate volume
- The `/home` volume receives the **largest weight (5)**, making it the primary beneficiary of surplus space

### CUDA Considerations
When CUDA components (`nvidia`, `cuda-container`) are selected:
- `/usr` minimum and maximum are raised to **80 GiB** (measured requirement: 17 GiB right after CUDA install)
- This increases the minimum disk size requirement by ~50 GiB

Sources: [main.yml#L470-L481](roles/osbuild/defaults/main.yml#L470-L481), [disk_layout.yml#L28-L32](roles/osbuild/tasks/disk_layout.yml#L28-L32)

---

## Compliant Layout Configuration

The compliant layout is designed for security-hardened systems and implements strict separation of directories with specific mount options.

### Fixed Volumes
| Mount Point | Size | Mount Options | Purpose |
|-------------|------|---------------|---------|
| `/` | 35 GiB | `noatime` | Root filesystem |
| `/usr` | 60 GiB (80 GiB with CUDA) | `nodev,noatime` | User binaries |
| `/var/tmp` | 8 GiB | `nodev,nosuid,noexec,noatime` | Temporary files with strict isolation |
| `/var/log` | 10 GiB | `nodev,nosuid,noexec,noatime` | Log files |
| `/var/log/audit` | 4-10 GiB | `nodev,nosuid,noexec,noatime` | Audit logs (size depends on profile) |

### Variable Volumes
| Mount Point | Minimum | Maximum | Weight | Mount Options |
|-------------|---------|---------|--------|---------------|
| `/var` | 40 GiB | 185 GiB | 2 | `nodev,nosuid,noatime` |
| `/home` | 10 GiB | Unlimited | 5 | `nodev,nosuid,noatime` |

### Audit Volume Sizing
The `/var/log/audit` volume size is determined by the hardening profile:
- **CIS L2 Workstation**: 4 GiB
- **PCI-DSS**: 4 GiB
- **HIPAA**: 10 GiB

### Temporary Filesystem Options
The compliant layout supports two `/tmp` configurations:
- **tmpfs** (default): `/tmp` is a RAM-based filesystem with `nodev,nosuid,noexec,mode=1777,size=8192M`
- **lv**: A separate 8 GiB logical volume with `nodev,nosuid,noexec` mount options

Sources: [main.yml#L445-L469](roles/osbuild/defaults/main.yml#L445-L469), [kickstart.toml.j2#L55-L57](roles/osbuild/templates/kickstart.toml.j2#L55-L57)

---

## Minimum Disk Size Calculation

The [`minimum_disk_gib()`](roles/osbuild/filter_plugins/disk_layout.py#L120-L128) function determines the smallest whole GiB disk that can accommodate a given layout:

```python
def minimum_disk_gib(layout, params):
    p = _params(layout, params)
    for size in range(1, LARGEST_DISK_GIB + 1):
        if _try(size, layout, p) is not None:
            return size
    raise AnsibleFilterError(f"the {layout} layout does not fit on any disk up to {LARGEST_DISK_GIB} GiB")
```

**Behavior**:
- Iterates from 1 GiB upward until a valid layout is found
- Returns the first size where all volume minimums fit within the usable space
- Raises an error if no valid size is found up to 64 TiB (`LARGEST_DISK_GIB`)

### Example Minimum Sizes
| Layout | CUDA | Audit Profile | Minimum Disk Size |
|--------|------|---------------|-------------------|
| simple | No | N/A | ~100 GiB |
| simple | Yes | N/A | ~150 GiB |
| compliant | No | CIS/PCI-DSS | ~130 GiB |
| compliant | No | HIPAA | ~135 GiB |
| compliant | Yes | CIS/PCI-DSS | ~180 GiB |

Sources: [test_disk_sizing.py#L60-L120](tests/test_disk_sizing.py#L60-L120)

---

## Kickstart Integration

The computed layout is integrated into the installer kickstart through a multi-stage process:

### Stage 1: Generation-Time Computation
[`tasks/disk_layout.yml`](roles/osbuild/tasks/disk_layout.yml) computes the layout and stores it in `_osbuild_disk_layout`:

```yaml
_osbuild_disk_layout: >-
  {{ osbuild_disk_size_gib | int | syncopated_disk_layout(_layout, _params) }}
```

### Stage 2: Template Rendering
[`templates/kickstart.toml.j2`](roles/osbuild/templates/kickstart.toml.j2) renders the layout into the blueprint:

```toml
[customizations.installer.kickstart]
contents = '''
...
%pre --interpreter=/usr/bin/bash --erroronfail
cat >/tmp/syncopated-layout.env <<'EOF'
DECLARED_MIB={{ _osbuild_disk_layout.disk_mib }}
DISK_SERIAL={{ osbuild_disk_serial }}
COUNTDOWN={{ osbuild_kickstart_countdown | int }}
EOF
cat >/tmp/syncopated-layout.ks <<'EOF'
ignoredisk --only-use=@DISK@
zerombr
clearpart --all --initlabel --disklabel=gpt --drives=@DISK@
bootloader --boot-drive=@DISK@
reqpart
part /boot --size=2048 --fstype=xfs --ondisk=@DISK@
part pv.00 --size=1 --grow --ondisk=@DISK@
volgroup vg00 pv.00
{% for v in _osbuild_disk_layout.volumes %}
logvol {{ v.mount }} --vgname=vg00 --name={{ v.name }} --size={{ v.size_mib }} --fstype=xfs{{ (' --fsoptions="' ~ v.fsoptions ~ '"') if v.fsoptions else '' }}
{% endfor %}
EOF
%end
'''
```

### Stage 3: Installer %pre Script
[`templates/kickstart/syncopated.ks.j2`](roles/osbuild/templates/kickstart/syncopated.ks.j2) contains the installer script that:
1. Validates the target disk
2. Displays a countdown with disk information
3. Handles surplus space for larger disks by allocating the excess to `/home`
4. Writes the final partition layout to `/tmp/partitions.ks`

**Surplus Handling Logic**:
```bash
extra=$((total - DECLARED_MIB))
sed "s/@DISK@/$best/g" "$LAYOUT_KS" | awk -v extra="$extra" '
  /^logvol \/home / && match($0, /--size=[0-9]+/) {
    n = substr($0, RSTART + 7, RLENGTH - 7) + extra
    $0 = substr($0, 1, RSTART - 1) "--size=" n substr($0, RSTART + RLENGTH)
  }
  { print }' >"$OUT"
```

Sources: [disk_layout.yml](roles/osbuild/tasks/disk_layout.yml), [kickstart.toml.j2](roles/osbuild/templates/kickstart.toml.j2), [syncopated.ks.j2](roles/osbuild/templates/kickstart/syncopated.ks.j2#L1-L100)

---

## Validation and Testing

The disk sizing logic is thoroughly tested in [`tests/test_disk_sizing.py`](tests/test_disk_sizing.py), which verifies:

1. **Invariant Checking**: For every layout at multiple disk sizes:
   - All volumes receive at least their minimum size
   - No volume exceeds its maximum size
   - The sum of assigned space plus unassigned space equals usable space
   - The reserve is never less than 0

2. **Boundary Conditions**:
   - Minimum disk size fits all minimums
   - One GiB less than minimum fails with appropriate error
   - Large disks (4 TiB) cap volumes at their maxima

3. **Historical Compatibility**:
   - Results match the old installer `%pre` `allocate()` function from kickstart.bats v0.5.0
   - Exact size matching for known disk sizes (100 GiB, 119 GiB, 233 GiB, 477 GiB, 931 GiB)

4. **Layout-Specific Tests**:
   - Simple layout drops `/home` when space is insufficient
   - Compliant layout enforces fixed sizes for critical volumes
   - CUDA components increase `/usr` size appropriately
   - `/tmp` as LV adds a fixed 8 GiB volume with correct mount options

Sources: [test_disk_sizing.py](tests/test_disk_sizing.py)

---
## Configuration Reference

### Global Parameters
| Parameter | Default | Description |
|-----------|---------|-------------|
| `BUFFER_MIB` | 4096 | Space reserved for `/boot`, EFI, and LVM metadata |
| `MIB_PER_GIB` | 1024 | Conversion factor |
| `LARGEST_DISK_GIB` | 65536 | Maximum disk size to consider (64 TiB) |
| `NO_MAX` | 2^50 | Internal constant for unlimited maximum |

### Simple Layout Parameters
| Parameter | Default | Range |
|-----------|---------|-------|
| `reserve_percent` | 8 | 0-99 |
| `reserve_max_gib` | 64 | 0-∞ |
| `root_min_gib` | 20 | 0-64 |
| `root_max_gib` | 64 | root_min_gib-∞ |
| `root_weight` | 1 | 0-∞ |
| `usr_min_gib` | 30 | 0-110 |
| `usr_max_gib` | 110 | usr_min_gib-∞ |
| `usr_weight` | 3 | 0-∞ |
| `var_min_gib` | 30 | 0-110 |
| `var_max_gib` | 110 | var_min_gib-∞ |
| `var_weight` | 3 | 0-∞ |
| `home_min_gib` | 20 | 0-∞ |
| `home_weight` | 5 | 0-∞ |

### Compliant Layout Parameters
| Parameter | Default | Range |
|-----------|---------|-------|
| `compliant_reserve_percent` | 8 | 0-99 |
| `compliant_root_gib` | 35 | Fixed |
| `compliant_usr_gib` | 60 | Fixed (80 with CUDA) |
| `compliant_tmp_gib` | 8 | Fixed |
| `compliant_var_tmp_gib` | 8 | Fixed |
| `compliant_var_log_gib` | 10 | Fixed |
| `compliant_audit_gib` | 4-10 | Fixed (profile-dependent) |
| `compliant_var_min_gib` | 40 | 0-185 |
| `compliant_var_max_gib` | 185 | compliant_var_min_gib-∞ |
| `compliant_var_weight` | 2 | 0-∞ |
| `compliant_home_min_gib` | 10 | 0-∞ |
| `compliant_home_weight` | 5 | 0-∞ |

Sources: [main.yml#L445-L481](roles/osbuild/defaults/main.yml#L445-L481)

---
## Error Handling

The system provides clear error messages for invalid configurations:

1. **Insufficient Disk Space**:
   ```
   disk.size_gib=100 is too small for the simple layout; it needs at least 105 GiB
   ```

2. **Invalid Layout Name**:
   ```
   layout must be simple or compliant, got 'fancy'
   ```

3. **Missing Parameters**:
   ```
   disk layout parameters missing: compliant_audit_gib, compliant_usr_gib
   ```

4. **Invalid Parameter Values**:
   ```
   reserve percent must be below 100, got 100
   root_min_gib (64) is larger than root_max_gib (60)
   ```

Sources: [disk_layout.py#L145-L156](roles/osbuild/filter_plugins/disk_layout.py#L145-L156), [disk_layout.py#L100-L118](roles/osbuild/filter_plugins/disk_layout.py#L100-L118)

---
## Design Rationale

### Why Generation-Time Computation?
1. **Predictability**: Volume sizes are known before installation begins
2. **Validation**: The blueprint can be validated for disk size requirements before building
3. **Flexibility**: The installer only needs to handle disk selection and surplus allocation
4. **Consistency**: All builds with the same parameters produce identical partition layouts

### Why Proportional Distribution?
1. **Fairness**: Volumes receive space according to their importance (weight)
2. **Determinism**: The same inputs always produce the same outputs
3. **Efficiency**: Computationally simple O(n) algorithm
4. **Safety**: Maximum sizes prevent any single volume from consuming all available space

### Why XFS?
- XFS cannot shrink, so volumes are sized conservatively with the ability to grow later
- The reserve space allows for post-installation growth using `lvextend -r`
- XFS provides excellent performance for large files and directories

Sources: [disk_layout.py#L1-L30](roles/osbuild/filter_plugins/disk_layout.py#L1-L30)

---
## Next Steps

- **For understanding the broader architecture**: See [Architecture: Three-Layer Stack (Base Image, Host, User)](7-architecture-three-layer-stack-base-image-host-user)
- **For working with blueprints**: See [Component-Based Blueprint Composition](9-component-based-blueprint-composition)
- **For hardening details**: See [OpenSCAP Hardening Profiles (CIS, PCI-DSS, HIPAA)](10-openscap-hardening-profiles-cis-pci-dss-hipaa)
- **For traditional ISO builds**: See [Traditional ISO Builds](12-traditional-iso-builds)