#!/bin/bash

# VS Code installed before OhMyDebn turned off its telemetry gets it turned
# off here, once (see ohmydebn-vscode-telemetry-off). Without VS Code this
# does nothing; its installer does it later.
/usr/share/ohmydebn/bin/ohmydebn-vscode-telemetry-off || true
