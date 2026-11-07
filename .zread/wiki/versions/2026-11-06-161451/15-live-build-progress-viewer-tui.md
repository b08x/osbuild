The **Live Build Progress Viewer (TUI)** is a terminal-based interface for monitoring real-time progress of OSBuild image builds across multiple hosts. It provides a unified view with one panel per builder host, displaying build phase, stage, progress bars, elapsed time, and recent log lines. The viewer is built on the [Bubble Tea](https://github.com/charmbracelet/bubbletea) TUI framework and integrates with OSBuild's progress JSON Lines format.

## Architecture Overview

The viewer follows a **Model-View-Update** pattern with the following core components:

```mermaid
graph TD
    A[CLI Entry Point] --> B[Model]
    B --> C[Panel]
    B --> D[Source]
    D --> E[LocalSource]
    D --> F[SshSource]
    D --> G[InvalidSource]
    B --> H[Messages]
    H --> I[LineMessage]
    H --> J[SourceErrorMessage]
    H --> K[WaitingMessage]
    H --> L[TickMessage]
    C --> M[Lipgloss Rendering]
    C --> N[Bubbles Progress Bars]
```

**Core Components:**
- **CLI**: Command-line interface (`bin/osbuild-progress`) for argument parsing and TUI initialization
- **Model**: Central Bubble Tea model managing panels and sources
- **Panel**: Visual representation of a single host's build state
- **Source**: Data providers (local file polling or SSH tail) for each host
- **Messages**: Event system for inter-component communication

Sources: [bin/osbuild-progress](bin/osbuild-progress#L1-L10), [lib/osbuild_progress_viewer/cli.rb](lib/osbuild_progress_viewer/cli.rb#L1-L72), [lib/osbuild_progress_viewer/model.rb](lib/osbuild_progress_viewer/model.rb#L1-L133)

## Usage

### Command Line Interface
```bash
bundle exec bin/osbuild-progress [HOST] [--file PATH] [--exit-on-done] [--inventory PATH]
```

**Arguments:**
| Argument | Description | Default |
|----------|-------------|---------|
| `HOST` | Filter to a specific host from the inventory group `builder` | All hosts |
| `--file PATH` | Override the progress file path for all hosts | `/var/tmp/osbuild-logs/current.progress.jsonl` |
| `--exit-on-done` | Automatically quit when all panels show a result | Disabled |
| `--inventory PATH` | Path to Ansible YAML inventory file | `inventory/hosts.yml` |

**Controls:**
- `q` or `Ctrl+C`: Quit the TUI
- The viewer automatically refreshes every 250ms (configurable via `Model::TICK`)

Sources: [lib/osbuild_progress_viewer/cli.rb](lib/osbuild_progress_viewer/cli.rb#L12-L20), [lib/osbuild_progress_viewer/cli.rb](lib/osbuild_progress_viewer/cli.rb#L30-L50)

### Inventory Configuration
The viewer reads from an Ansible-style YAML inventory file to discover builder hosts. Hosts are organized under the `builder` group:

```yaml
all:
  children:
    builder:
      hosts:
        gir:
          ansible_connection: local
          ansible_host: 192.168.41.10
        tinybot:
          ansible_host: 192.168.41.11
```

**Host Connection Types:**
- **Local**: Uses `LocalSource` to poll the progress file directly
- **Remote**: Uses `SshSource` to tail the progress file via SSH

Sources: [lib/osbuild_progress_viewer/inventory.rb](lib/osbuild_progress_viewer/inventory.rb#L1-L67), [inventory/hosts.yml](inventory/hosts.yml#L1-L17)

## Implementation Details

### Data Flow
```mermaid
sequenceDiagram
    participant CLI
    participant Model
    participant Source
    participant Panel
    participant TUI

    CLI->>Model: Initialize with inventory
    Model->>Source: Create sources for each host
    Model->>Panel: Create panels for each host
    Model->>TUI: Start Bubble Tea loop
    loop Polling
        TUI->>Model: TickMessage (every 250ms)
        Model->>Source: poll()
        Source-->>Model: LineMessage/ErrorMessage/WaitingMessage
        Model->>Panel: apply(record)
        Model->>TUI: Render view
    end
    TUI->>Model: KeyMessage (q)
    Model->>TUI: QuitCommand
```

### Panel Rendering
Each panel displays:
1. **Header**: Host name, blueprint, distribution, and image type
2. **State Lines**:
   - Current phase (e.g., "build", "manifest")
   - Pipeline and stage with spinner animation
   - Progress bar (determinate or indeterminate)
   - Elapsed time
3. **Log Lines**: Last 5 log messages (configurable via `Panel::LOG_LINES`)
4. **Result Banner**: Colored status banner (green for FINISHED, red for FAILED)

**Visual Elements:**
- **Progress Bars**: Uses `Bubbles::Progress` for determinate progress
- **Indeterminate Progress**: Animated bar with moving block (`░` and `█`)
- **Spinners**: Animated spinner for active stages
- **Color Coding**: ANSI color codes for status banners

Sources: [lib/osbuild_progress_viewer/panel.rb](lib/osbuild_progress_viewer/panel.rb#L1-L141)

### Data Sources
The viewer supports three types of sources:

| Source Type | Description | Process Spawned | Use Case |
|-------------|-------------|-----------------|----------|
| `LocalSource` | Polls local progress file | No | Local builds or controller-side monitoring |
| `SshSource` | Tails remote progress file via SSH | Yes (`ssh -o BatchMode=yes -- HOST tail -n +1 -F PATH`) | Remote builder hosts |
| `InvalidSource` | Represents refused configurations | No | Security: invalid ansible_host values |

**Security Features:**
- **SSH Command Construction**: Uses `Shellwords.escape` for remote paths
- **Host Validation**: Rejects ansible_host values containing SSH options (e.g., `-oProxyCommand=...`)
- **Batch Mode**: Always uses `BatchMode=yes` to prevent interactive authentication
- **Process Isolation**: Runs SSH in a separate process group for clean termination

Sources: [lib/osbuild_progress_viewer/sources.rb](lib/osbuild_progress_viewer/sources.rb#L1-L157)

### Message Types
The viewer uses a message-passing architecture with the following message types:

| Message Type | Purpose | Data |
|--------------|---------|------|
| `LineMessage` | New line from a progress file | `host`, `line` |
| `SourceErrorMessage` | Source failure (SSH exit, file error) | `host`, `text`, `status` |
| `WaitingMessage` | Progress file not yet available | `host`, `path` |
| `TickMessage` | Periodic refresh trigger | None |
| `Bubbletea::KeyMessage` | Keyboard input | `key` |

Sources: [lib/osbuild_progress_viewer/messages.rb](lib/osbuild_progress_viewer/messages.rb#L1-L43)

### Progress Data Processing
The viewer processes JSON Lines format from OSBuild's progress files:

1. **Line Parsing**: Each line is parsed as JSON and validated against `OsbuildProgress::Record`
2. **Header Detection**: Header records trigger a new build context, clearing previous state
3. **Log Handling**: Log messages are sanitized and truncated to `Panel::LOG_WIDTH` (160 chars)
4. **Size Limits**: Lines exceeding `Model::MAX_LINE` (65,536 bytes) are discarded
5. **Sanitization**: All text is processed by `Sanitizer.call` to remove:
   - Terminal escape sequences (OSC, CSI, etc.)
   - Control characters
   - ANSI color codes

Sources: [lib/osbuild_progress_viewer/model.rb](lib/osbuild_progress_viewer/model.rb#L80-L100), [lib/osbuild_progress_viewer/sanitizer.rb](lib/osbuild_progress_viewer/sanitizer.rb#L1-L25)

## Error Handling
The viewer implements robust error handling:

1. **Source Errors**:
   - SSH connection failures display in the affected panel only
   - Errors are logged to `~/.cache/osbuild-progress/viewer.log`
   - The viewer continues running for other hosts

2. **Malformed Data**:
   - Invalid JSON lines are skipped and logged
   - Oversized lines are discarded with a warning
   - Non-UTF-8 data is scrubbed

3. **Missing Files**:
   - Displays "waiting for" state until file appears
   - Automatically detects file rotation via inode tracking

4. **Security**:
   - Invalid ansible_host values are refused before spawning processes
   - SSH commands are constructed safely without shell injection

Sources: [lib/osbuild_progress_viewer/model.rb](lib/osbuild_progress_viewer/model.rb#L105-L133), [lib/osbuild_progress_viewer/sources.rb](lib/osbuild_progress_viewer/sources.rb#L80-L157)

## Testing
The viewer includes comprehensive test coverage:

### Test Types
| Test Type | Location | Coverage |
|-----------|----------|----------|
| Unit Tests (RSpec) | `spec/osbuild_progress_viewer/` | Model, Sources, Inventory |
| Feature Tests (Cucumber) | `features/viewer.feature` | CLI, Panel Rendering, Exit Conditions |
| Security Tests | `features/viewer.feature` | STRIDE categories (Spoofing, Tampering, etc.) |

### Key Test Scenarios
- Multi-host panel rendering
- Progress bar accuracy (25%, 50%, etc.)
- Result banner colors (green/red)
- Error state isolation (one panel fails, others continue)
- File rotation detection
- SSH command safety
- Terminal escape sequence sanitization

Sources: [spec/osbuild_progress_viewer/model_spec.rb](spec/osbuild_progress_viewer/model_spec.rb#L1-L190), [spec/osbuild_progress_viewer/sources_spec.rb](spec/osbuild_progress_viewer/sources_spec.rb#L1-L62), [features/viewer.feature](features/viewer.feature#L1-L213)

## Dependencies
The viewer requires the following Ruby gems:

| Gem | Purpose | Version |
|-----|---------|---------|
| `bubbletea` | TUI framework | ~> 0.1.4 |
| `bubbles` | Progress bars and spinners | ~> 0.1.1 |
| `lipgloss` | Terminal styling | ~> 0.2.2 |
| `ratatui_ruby` | Terminal UI components | ~> 1.5 |
| `osbuild_progress` | Progress file parsing | ~> 0.1.0 |
| `facets` | String/Regexp utilities | ~> 4.0 |

Sources: [Gemfile](Gemfile#L1-L43)

## Next Steps
For a deeper understanding of the progress data format, see [Progress File Parsing and JSON Lines Format](16-progress-file-parsing-and-json-lines-format). To explore how builds are executed, refer to [Essential Justfile Recipes](3-essential-justfile-recipes).