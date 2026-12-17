//go:build darwin || ios

package libmihomo

import "golang.org/x/sys/unix"

// TunnelFD finds the utun file descriptor owned by the Network Extension and
// returns it (kept for compatibility with the extension's legacy tunnel mode).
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
