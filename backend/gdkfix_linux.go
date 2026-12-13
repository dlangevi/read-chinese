//go:build linux

package backend

// #cgo pkg-config: gtk+-3.0
// #include <gtk/gtk.h>
import "C"

import "log"

// FixScreenResolution works around a WebKitGTK bug: it derives page zoom
// from gdk_screen_get_resolution() but doesn't handle GDK's "unset"
// sentinel (-1 dpi, common under Wayland), corrupting every page's
// viewport. Force a sane value before Wails creates the first WebKit
// context. See github.com/egoist/mygo/issues/2175.
func FixScreenResolution() {
	C.gtk_init(nil, nil)

	screen := C.gdk_screen_get_default()
	if screen == nil {
		return
	}

	resolution := C.gdk_screen_get_resolution(screen)
	if resolution < 48 {
		log.Printf("GDK screen resolution unset (%v dpi), forcing 96", float64(resolution))
		C.gdk_screen_set_resolution(screen, C.gdouble(96.0))
	}
}
