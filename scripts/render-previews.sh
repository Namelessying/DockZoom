#!/bin/bash
# Render offscreen fixtures, never another application's window or the user's desktop.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build/ui
DOCKZOOM_RENDER_DIR="$PWD/.build/ui" swift test --jobs 2 --filter PanelRenderTests
swiftc -parse-as-library Sources/DockZoom/{DockZoomIcon,DockMark,PanelStyle,AppVersion}.swift \
    Sources/Launcher/LauncherView.swift scripts/make-menu-preview.swift -o .build/preview-launcher
.build/preview-launcher
for image in settings settings-light general general-light menu-bar launcher; do
    cp ".build/ui/$image.png" "images/$image.png"
done
