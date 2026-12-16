// Package libmihomo exposes the mihomo (Clash.Meta) core to iOS/macOS via gomobile.
package libmihomo

import (
	"os"

	"github.com/metacubex/mihomo/constant"
	"github.com/metacubex/mihomo/hub"
	"github.com/metacubex/mihomo/hub/executor"
	"golang.org/x/sys/unix"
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

// TunnelFD finds the utun file descriptor owned by the Network Extension and
// returns it so mihomo can use the system tunnel directly (file-descriptor).
func TunnelFD() int32 {
	const utunName = "com.apple.net.utun_control"
	info := &unix.CtlInfo{}
	copy(info.Name[:], utunName)
	for fd := 0; fd < 1024; fd++ {
		addr, err := unix.Getpeername(fd)
		if err != nil {
			continue
		}
		addrCTL, ok := addr.(*unix.SockaddrCtl)
		if !ok {
			continue
		}
		if info.Id == 0 {
			if err = unix.IoctlCtlInfo(fd, info); err != nil {
				continue
			}
		}
		if addrCTL.ID == info.Id {
			return int32(fd)
		}
	}
	return -1
}
