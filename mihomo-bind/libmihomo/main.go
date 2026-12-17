// Package libmihomo exposes the sing-box kernel to iOS via gomobile.
// (The package keeps its historical name so the Swift/ObjC symbol names stay
// unchanged; the actual kernel is sing-box.)
package libmihomo

import (
	"context"
	"os"
	"sync"

	"github.com/sagernet/sing-box"
	"github.com/sagernet/sing-box/include"
	"github.com/sagernet/sing-box/option"
	sjjson "github.com/sagernet/sing/common/json"
)

var (
	mu       sync.Mutex
	instance *box.Box
)

// Start parses a Clash YAML config, converts it to sing-box and starts the core.
func Start(configContent string, homeDir string) error {
	mu.Lock()
	defer mu.Unlock()
	if instance != nil {
		_ = instance.Close()
		instance = nil
	}
	if homeDir != "" {
		_ = os.MkdirAll(homeDir, 0o700)
		_ = os.Chdir(homeDir)
	}
	jsonConfig, err := clashYAMLToSingbox(configContent)
	if err != nil {
		return err
	}
	var opts option.Options
	parseCtx := include.Context(context.Background())
	if err := sjjson.UnmarshalContext(parseCtx, []byte(jsonConfig), &opts); err != nil {
		return err
	}
	ctx := include.Context(context.Background())
	boxInstance, err := box.New(box.Options{Context: ctx, Options: opts})
	if err != nil {
		return err
	}
	if err := boxInstance.Start(); err != nil {
		_ = boxInstance.Close()
		return err
	}
	instance = boxInstance
	return nil
}

// Stop shuts the core down.
func Stop() {
	mu.Lock()
	defer mu.Unlock()
	if instance != nil {
		_ = instance.Close()
		instance = nil
	}
}

// Version returns the kernel version.
func Version() string {
	return "sing-box"
}
