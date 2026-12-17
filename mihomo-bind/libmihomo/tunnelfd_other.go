//go:build !darwin && !ios

package libmihomo

// TunnelFD is only meaningful in the iOS Network Extension.
func TunnelFD() int32 { return -1 }
