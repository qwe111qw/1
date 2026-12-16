// Package libmihomo exposes the mihomo (Clash.Meta) core to iOS/macOS via gomobile.
package libmihomo

import (
	"os"

	"github.com/metacubex/mihomo/constant"
	"github.com/metacubex/mihomo/hub"
	"github.com/metacubex/mihomo/hub/executor"
)

// Start parses a Clash/mihomo YAML config and starts the core.
func Start(configContent string, homeDir string) error {
	if homeDir != "" {
		_ = os.MkdirAll(homeDir, 0o700)
		constant.SetHomeDir(homeDir)
	}
	return hub.Parse([]byte(configContent))
}

// Stop shuts the core down.
func Stop() {
	executor.Shutdown()
}

// Version returns the embedded mihomo version.
func Version() string {
	return constant.Version
}
