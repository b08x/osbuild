This page documents the architectural design and implementation of OSBuild's progress file system, which uses JSON Lines format to provide real-time, structured logging of image build operations. The system enables both live monitoring and post-build analysis through a consistent, parseable format.

---

## **Architectural Overview**

The progress tracking system follows a **pipeline architecture** with three core components:

1. **Parser**: Transforms raw `image-builder --progress verbose` output into structured `ProgressRecord` objects
2. **Writer**: Appends records as JSON Lines to a build-specific file with atomic symlink management
3. **Viewer**: Provides real-time monitoring through TUI and CLI interfaces

```mermaid
graph TD
    A[image-builder verbose output] -->|raw text lines| B[Parser]
    B -->|ProgressRecord objects| C[Writer]
    C -->|JSON Lines file| D[.progress.jsonl]
    D -->|atomic symlink| E[current.progress.jsonl]
    E --> F[Viewer CLI]
    E --> G[TUI Display]
    E --> H[Post-build Analysis]
```

**Key Design Principles**:
- **Append-only**: Progress files are never modified after creation, ensuring auditability
- **Atomic operations**: Symlink updates use temporary files with atomic renames
- **Security-first**: Strict path validation, mode enforcement (0644), and symlink attack prevention
- **Resilient parsing**: Never raises on malformed input; converts unknown lines to log records
- **Real-time**: Each record is flushed immediately to disk for live monitoring

Sources: [features/progress_file.feature](features/progress_file.feature#L1-L98), [gems/osbuild_progress/lib/osbuild_progress/writer.rb](gems/osbuild_progress/lib/osbuild_progress/writer.rb#L1-L77)

---

## **JSON Lines Format Specification**

### **File Structure**
- **Location**: `{osbuild_log_dir}/{blueprint_name}-{epoch}.progress.jsonl`
- **Symlink**: `{osbuild_log_dir}/current.progress.jsonl` → newest progress file
- **Default directory**: `/var/tmp/osbuild-logs` (world-writable, sticky parent)
- **Encoding**: UTF-8 bytes, written in binary mode to prevent transcoding

**File Naming Convention**:
```
{blueprint_name}-{start_epoch}.progress.jsonl
```
- `blueprint_name`: The name of the OSBuild blueprint (e.g., `fixture-ok`)
- `start_epoch`: 10-digit Unix timestamp marking build start
- Extension: `.progress.jsonl` explicitly indicates JSON Lines format

Sources: [features/progress_file.feature](features/progress_file.feature#L1-L10), [gems/osbuild_progress/lib/osbuild_progress/writer.rb](gems/osbuild_progress/lib/osbuild_progress/writer.rb#L15-L25)

### **Record Schema**

#### **Base ProgressRecord Fields**
Every record contains exactly these fields in this order:

| Field | Type | Description | Example |
|-------|------|-------------|---------|
| `ts` | String | ISO8601 timestamp with UTC offset | `"2026-10-29T08:00:00Z"` |
| `event` | String | Event type | `"phase"`, `"stage"`, `"log"`, `"result"` |
| `phase` | String\|null | Build phase | `"manifest"`, `"build"`, `"export"`, `null` |
| `pipeline` | String\|null | Current pipeline name | `"os"`, `"build"`, `"image"`, `null` |
| `stage` | String\|null | Current stage identifier | `"org.osbuild.rpm"`, `null` |
| `step` | Integer\|null | Current step number | `4`, `null` |
| `total` | Integer\|null | Total steps (currently always `null`) | `null` |
| `elapsed_s` | Integer | Seconds since build start | `120` |
| `message` | String\|null | Human-readable message | `"⏱  Duration: 87.74s"`, `null` |

#### **Result Record Fields (Additional)**
Result records include all base fields plus:

| Field | Type | Description | Example |
|-------|------|-------------|---------|
| `status` | String | Final build status | `"FINISHED"`, `"FAILED"` |
| `image_path` | String\|null | Absolute path to built image | `"/var/tmp/ib-fixture/out-ok/image.qcow2"`, `null` |
| `exit_code` | Integer | Process exit code | `0`, `1` |

Sources: [gems/osbuild_progress/lib/osbuild_progress/record.rb](gems/osbuild_progress/lib/osbuild_progress/record.rb#L1-L70)

### **Event Types and State Machine**

```mermaid
stateDiagram-v2
    [*] --> Manifest: Manifest generation step
    Manifest --> Build: Image building step
    Build --> Export: manifest - finished successfully
    Export --> Result: Image build successful
    Result --> [*]

    note right of Manifest
        Phase: depsolve, manifest
        Pipeline: null
        Stage: null
    end note

    note right of Build
        Phase: build
        Pipeline: source, build, os, etc.
        Stage: org.osbuild.*
    end note

    note right of Export
        Phase: export
        Pipeline: image, qcow2, etc.
        Stage: org.osbuild.*
    end note
```

**Event Type Hierarchy**:
- **`phase`**: Marks transition between major build phases (manifest, build, export)
- **`stage`**: Indicates entry into a new processing stage with pipeline context
- **`log`**: General log messages, including duration measurements
- **`result`**: Final build status (always the last record)

Sources: [gems/osbuild_progress/lib/osbuild_progress/parser.rb](gems/osbuild_progress/lib/osbuild_progress/parser.rb#L8-L20), [features/progress_parser.feature](features/progress_parser.feature#L20-L40)

---

## **Parser Implementation**

### **Input Processing Pipeline**

```mermaid
flowchart LR
    A[Raw Line] --> B[normalize]
    B --> C[classify]
    C --> D[build record]
    D --> E[write to file]
    
    subgraph Processing
    B -->|strip, scrub, chomp| B1[UTF-8 validation]
    C -->|regex matching| C1[phase detection]
    C --> C2[pipeline detection]
    C --> C3[stage detection]
    C --> C4[duration detection]
    C --> C5[success detection]
    C --> C6[default: log]
    end
```

### **Pattern Matching Rules**

The parser uses regex patterns to classify input lines:

| Pattern | Event Type | Action |
|---------|------------|--------|
| `"Manifest generation step"` | `phase` | Set phase to `"manifest"` |
| `"Image building step"` | `phase` | Set phase to `"build"` |
| `"manifest - finished successfully"` | `phase` | Set phase to `"export"` |
| `/^Pipeline (\S+): [0-9a-f]{64}$/` | `log` | Set pipeline context, clear stage |
| `/^(org\.osbuild\.[a-z0-9_.-]+): [0-9a-f]{64} \{$/` | `stage` | Set stage context, increment step |
| `/^⏱  Duration: ([0-9]+(?:\.[0-9]+)?)s$/` | `log` | Record duration for open stage |
| `/^Image build successful: (.+)$/` | `log` | Capture image path candidate |

**Security Features**:
- **Redaction**: Automatically replaces sensitive data (passwords, hashes) with `[REDACTED]`
- **Path Validation**: Image paths are resolved against CWD and rejected if outside
- **Line Truncation**: Maximum message length of 4096 characters
- **Invalid Byte Handling**: Replaces invalid UTF-8 with U+FFFD replacement character

Sources: [gems/osbuild_progress/lib/osbuild_progress/parser.rb](gems/osbuild_progress/lib/osbuild_progress/parser.rb#L22-L129), [gems/osbuild_progress/lib/osbuild_progress/redactor.rb](gems/osbuild_progress/lib/osbuild_progress/redactor.rb#L1-L21)

### **Context Tracking**

The parser maintains **build context** that is inherited by log records:

```ruby
@context = {
  phase: nil,      # Current phase: manifest, build, export
  pipeline: nil,   # Current pipeline name
  stage: nil,      # Current stage identifier
  step: nil,       # Current step number (integer)
  total: nil       # Total steps (currently unused)
}
```

**Context Propagation Rules**:
- Phase changes reset pipeline and stage
- Pipeline changes clear stage but preserve phase
- Stage changes increment step counter and set pipeline/stage
- Duration lines close the current stage and record timing

Sources: [gems/osbuild_progress/lib/osbuild_progress/parser.rb](gems/osbuild_progress/lib/osbuild_progress/parser.rb#L28-L35)

---

## **Writer Implementation**

### **File Operations**

**Security Measures**:
- **O_NOFOLLOW**: Refuses to write through symlinks
- **Mode 0644**: Enforces consistent permissions regardless of umask
- **Binary Mode**: Prevents encoding transcoding
- **Atomic Symlinks**: Uses temporary files with atomic rename for symlink updates

```ruby
# Symlink replacement process
1. Generate temporary name: "{link}.tmp{pid}.{random_hex}"
2. Create symlink: temporary_name → target_path
3. Atomic rename: temporary_name → link_path
4. Cleanup on failure: Remove temporary file
```

**File Creation**:
- Creates parent directories with mode 0755
- Opens files with `O_WRONLY | O_APPEND | O_CREAT | O_NOFOLLOW`
- Immediately sets mode to 0644
- Enables sync mode for immediate flushing

Sources: [gems/osbuild_progress/lib/osbuild_progress/writer.rb](gems/osbuild_progress/lib/osbuild_progress/writer.rb#L1-L77)

### **Record Writing**

Each record is written as:
```
{JSON.stringify(record)}\n
```

**Guarantees**:
- Each record is a complete, valid JSON object
- Each record is on its own line (JSON Lines format)
- Records are flushed immediately to disk
- File is always append-only

Sources: [gems/osbuild_progress/lib/osbuild_progress/writer.rb](gems/osbuild_progress/lib/osbuild_progress/writer.rb#L30-L35)

---

## **CLI Interface**

### **osbuild-progress-parse Command**

The CLI provides multiple operating modes:

| Mode | Command | Description |
|------|---------|-------------|
| **Pass-through** | `image-builder build ... \| osbuild-progress-parse --file PATH` | Parse stdin, write to file |
| **Result Append** | `osbuild-progress-parse --file PATH --result CODE` | Append final result record |
| **Poll Line** | `osbuild-progress-parse --poll-line PATH` | Output single status line |
| **Watch** | `osbuild-progress-parse --watch PATH [--interval SECONDS]` | Live monitoring |

**Options**:
- `--file PATH`: Output progress file path
- `--link PATH`: Symlink to maintain (e.g., `current.progress.jsonl`)
- `--cwd DIR`: Working directory for path resolution
- `--defer-result`: Don't append result record automatically
- `--interval SECONDS`: Polling interval for watch mode (default: 1.0)
- `--timeout SECONDS`: Timeout for watch mode

Sources: [gems/osbuild_progress/lib/osbuild_progress/cli.rb](gems/osbuild_progress/lib/osbuild_progress/cli.rb#L1-L139), [gems/osbuild_progress/exe/osbuild-progress-parse](gems/osbuild_progress/exe/osbuild-progress-parse)

### **Live Viewer (TUI)**

The `bin/osbuild-progress` script provides a multi-host TUI viewer:

```bash
# Start the live viewer
bundle exec bin/osbuild-progress [HOST] [--file PATH] [--exit-on-done]
```

**Features**:
- Real-time progress display
- Multi-host monitoring
- Automatic exit on build completion
- Custom file path specification

Sources: [bin/osbuild-progress](bin/osbuild-progress)

---

## **Progress File Lifecycle**

### **Build Process Integration**

```mermaid
sequenceDiagram
    participant Build as Ansible Playbook
    participant Parser as osbuild-progress-parse
    participant Writer as Writer
    participant File as .progress.jsonl
    participant Symlink as current.progress.jsonl

    Build->>Parser: Start with --file PATH --link LINK
    Parser->>Writer: Create file and symlink
    loop Build Execution
        Build->>Parser: stdin line
        Parser->>Writer: ProgressRecord
        Writer->>File: Append JSON line
    end
    Build->>Parser: Exit code
    Parser->>Writer: Result record
    Writer->>File: Append final line
    Writer->>Symlink: Atomic update (if new file)
```

### **File States**

| State | Description | Symlink Target |
|-------|-------------|----------------|
| **Initial** | No build running | None or previous build |
| **Active** | Build in progress | Current build's file |
| **Complete** | Build finished | Current build's file |
| **Multiple** | Multiple builds | Newest build's file |

**Guarantees**:
- Each build gets its own file with unique timestamp
- Previous build files are preserved for inspection
- `current.progress.jsonl` always points to the newest complete build
- Symlink updates are atomic (no broken symlink state)

Sources: [features/progress_file.feature](features/progress_file.feature#L20-L50)

---

## **Security Considerations**

### **STRIDE Analysis Mitigations**

| Threat | Mitigation | Implementation |
|--------|------------|----------------|
| **Tampering** | Symlink attack prevention | O_NOFOLLOW flag, explicit symlink checks |
| **Tampering** | Path traversal | Image path validation against CWD |
| **Elevation of Privilege** | Symlink redirect | Atomic symlink replacement, temp file cleanup |
| **Information Disclosure** | Secret leakage | Redactor removes passwords, hashes |
| **Denial of Service** | Large input | Line length limit (1MB), message truncation (4096) |
| **Information Disclosure** | File permissions | Mode 0644 enforcement, umask override |

**Security Properties**:
- Progress files are never executable
- Directory creation uses mode 0755
- File writes are atomic at the record level
- No data is ever overwritten (append-only)

Sources: [features/progress_file.feature](features/progress_file.feature#L52-L98), [features/progress_parser.feature](features/progress_parser.feature#L100-L184)

---

## **Error Handling and Resilience**

### **Parser Resilience**

**Malformed Input Handling**:
- Invalid UTF-8 bytes → Replaced with U+FFFD (�)
- Lines exceeding 1MB → Truncated to 4096 characters
- Unrecognized patterns → Converted to `log` records
- JSON-like lines → Treated as literal text, not parsed

**Edge Cases**:
```ruby
# These lines are safely handled:
"Pipeline os: not-a-hash"           # → log record
"org.osbuild.rpm: deadbeef {"       # → log record
"⏱  Duration: NaNs"                # → log record
"\xff\xfe invalid utf-8 bytes"      # → log record with scrubbed bytes
'{"event":"result","status":"FINISHED"}' # → log record (not result)
```

### **Writer Resilience**

**Failure Modes**:
- Directory creation failure → Raises with descriptive error
- Symlink at target path → Refuses to write through symlink
- Non-regular file → Refuses to open
- Permission denied → Raises with system error

**Recovery**:
- Pass-through mode continues even if file cannot be opened
- Exit status indicates file write failure (1) vs success (0)

Sources: [spec/osbuild_progress/parser_spec.rb](spec/osbuild_progress/parser_spec.rb#L80-L120), [spec/osbuild_progress/writer_spec.rb](spec/osbuild_progress/writer_spec.rb#L1-L180)

---
## **Performance Characteristics**

### **Throughput**
- **Parsing**: ~10,000 lines/second (benchmark with success.log: 1699 records)
- **Writing**: Limited by disk I/O, each record flushed immediately
- **Memory**: O(1) - constant memory usage regardless of build size

### **Latency**
- **Record flush**: Immediate (sync mode enabled)
- **Symlink update**: <1ms (atomic rename operation)
- **Polling**: Configurable interval (default: 1 second)

### **Scalability**
- **File size**: Unlimited (append-only)
- **Concurrent readers**: Multiple readers supported (atomic writes)
- **Concurrent writers**: Single writer per file (build process)

Sources: [gems/osbuild_progress/lib/osbuild_progress/writer.rb](gems/osbuild_progress/lib/osbuild_progress/writer.rb#L30-L40)

---
## **Integration Points**

### **Ansible Module Integration**

The progress tracking integrates with the `osbuild_image_build` Ansible module:

```yaml
- name: Build image with progress tracking
  osbuild_image_build:
    blueprint: "{{ osbuild_blueprint_name }}"
    progress_file: "{{ osbuild_log_dir }}/{{ osbuild_blueprint_name }}-{{ ansible_date_time.epoch }}.progress.jsonl"
    progress_link: "{{ osbuild_log_dir }}/current.progress.jsonl"
```

**Module Behavior**:
- Creates progress file with header record
- Streams image-builder output through parser
- Appends result record on completion
- Manages symlink atomically

Sources: [features/progress_file.feature](features/progress_file.feature#L1-L98)

### **Viewer Integration**

The viewer components consume progress files:

```ruby
# Poll for current status
PollLine.for_file("/var/tmp/osbuild-logs/current.progress.jsonl")
# => "[build] pipeline os · stage 4/22 org.osbuild.rpm · 2m15s"

# Watch for changes
Watch.new(path, interval: 1.0, timeout: nil).run
# => Returns exit code when result record appears
```

Sources: [gems/osbuild_progress/lib/osbuild_progress/poll_line.rb](gems/osbuild_progress/lib/osbuild_progress/poll_line.rb#L1-L133), [gems/osbuild_progress/lib/osbuild_progress/watch.rb](gems/osbuild_progress/lib/osbuild_progress/watch.rb#L1-L81)

---
## **Testing Strategy**

### **Test Coverage**

| Component | Test File | Coverage |
|-----------|-----------|----------|
| Parser | `spec/osbuild_progress/parser_spec.rb` | Pattern matching, context tracking, edge cases |
| Writer | `spec/osbuild_progress/writer_spec.rb` | File operations, symlink management, permissions |
| Record | `spec/osbuild_progress/record_spec.rb` | Schema validation, building, formatting |
| CLI | `spec/osbuild_progress/cli_spec.rb` | Command-line interface, options |
| Features | `features/progress_*.feature` | End-to-end behavior, security |

**Test Fixtures**:
- `spec/fixtures/image_builder/success.log`: 1725 lines, successful build
- `spec/fixtures/image_builder/failure.log`: 5 lines, failed build

Sources: [spec/osbuild_progress/parser_spec.rb](spec/osbuild_progress/parser_spec.rb#L1-L235), [spec/osbuild_progress/writer_spec.rb](spec/osbuild_progress/writer_spec.rb#L1-L180)

### **Security Testing**

**STRIDE Test Cases**:
- Symlink attacks (tampering, elevation of privilege)
- Path traversal (tampering)
- Large input handling (DoS)
- Secret leakage (information disclosure)
- Permission enforcement (information disclosure)

Sources: [features/progress_file.feature](features/progress_file.feature#L52-L98), [features/progress_parser.feature](features/progress_parser.feature#L100-L184)

---
## **Usage Examples**

### **Basic Usage**

```bash
# Parse a build and write progress
image-builder build --progress verbose my-blueprint.toml \
  | osbuild-progress-parse --file /var/tmp/osbuild-logs/my-blueprint-$(date +%s).progress.jsonl \
                           --link /var/tmp/osbuild-logs/current.progress.jsonl

# Append result after build completes
osbuild-progress-parse --file /var/tmp/osbuild-logs/my-blueprint-1234567890.progress.jsonl \
                       --result 0
```

### **Live Monitoring**

```bash
# Watch a specific progress file
osbuild-progress-parse --watch /var/tmp/osbuild-logs/current.progress.jsonl --interval 0.5

# Start the TUI viewer
bundle exec bin/osbuild-progress
```

### **Post-Build Analysis**

```ruby
# Read and analyze progress records
File.foreach("/var/tmp/osbuild-logs/current.progress.jsonl") do |line|
  record = JSON.parse(line)
  puts "Step #{record['step']}: #{record['message']}" if record['event'] == 'stage'
end
```

---
## **File Format Example**

### **Sample Progress File**

```json
{"ts":"2026-10-29T08:00:00Z","event":"log","phase":null,"pipeline":null,"stage":null,"step":null,"total":null,"elapsed_s":0,"message":"build blueprint=my-image distro=fedora-43 image_type=qcow2"}
{"ts":"2026-10-29T08:00:01Z","event":"phase","phase":"manifest","pipeline":null,"stage":null,"step":null,"total":null,"elapsed_s":1,"message":"Manifest generation step"}
{"ts":"2026-10-29T08:00:02Z","event":"log","phase":"manifest","pipeline":null,"stage":null,"step":null,"total":null,"elapsed_s":2,"message":"Building manifest for fedora-43-qcow2"}
{"ts":"2026-10-29T08:00:10Z","event":"phase","phase":"build","pipeline":null,"stage":null,"step":null,"total":null,"elapsed_s":10,"message":"Image building step"}
{"ts":"2026-10-29T08:00:11Z","event":"log","phase":"build","pipeline":null,"stage":null,"step":null,"total":null,"elapsed_s":11,"message":"Pipeline os: 75f1e0ddca4cf24c88e9a48c11beba5b9303349158407f86acde2c0d0b205419"}
{"ts":"2026-10-29T08:00:12Z","event":"stage","phase":"build","pipeline":"os","stage":"org.osbuild.rpm","step":1,"total":null,"elapsed_s":12,"message":"org.osbuild.rpm: 75f1e0ddca4cf24c88e9a48c11beba5b9303349158407f86acde2c0d0b205419 {"}
{"ts":"2026-10-29T08:01:40Z","event":"log","phase":"build","pipeline":"os","stage":"org.osbuild.rpm","step":1,"total":null,"elapsed_s":100,"message":"⏱  Duration: 87.74s"}
{"ts":"2026-10-29T08:05:00Z","event":"result","phase":"export","pipeline":"qcow2","stage":"org.osbuild.qemu","step":22,"total":null,"elapsed_s":300,"message":null,"status":"FINISHED","image_path":"/var/tmp/osbuild-images/out/my-image.qcow2","exit_code":0}
```

Sources: [spec/fixtures/image_builder/success.log](spec/fixtures/image_builder/success.log#L1-L50), [spec/fixtures/image_builder/failure.log](spec/fixtures/image_builder/failure.log)

---
## **Next Steps**

For related functionality, explore these pages:

- **[Live Build Progress Viewer (TUI)](15-live-build-progress-viewer-tui)**: Learn about the real-time terminal interface for monitoring builds
- **[Validating Intents Against Schema](5-validating-intents-against-schema)**: Understand how build configurations are validated
- **[Running Test Suites](6-running-test-suites)**: Execute the comprehensive test suite for progress tracking
- **[Architecture: Three-Layer Stack](7-architecture-three-layer-stack-base-image-host-user)**: Explore the overall OSBuild architecture