#!/usr/bin/env python3
"""GTK content for popup_daemon.py's "backlight" target: a layer-shell
popup holding one persistent brightness slider, bound to whichever
monitor is currently under the cursor (brightness.py's own
monitor-selection rule, which the slider satisfies for free -- while
it's being dragged the cursor is necessarily over this popup, which
sits on the one monitor that applies to).

No device list, unlike audio/mic -- there's nothing to pick here, just
a level to set, so this is the simplest of the popups: a header label
and a slider, no Gtk.ListBox at all.

build() is called once at daemon startup; refresh() every time the
popup is shown (skipped while the slider is being dragged -- see
window._dragging -- same reasoning as audio_popup.py/mic_popup.py).
There's no live external-change watcher (no brightness equivalent of
`pactl subscribe`), so unlike audio/mic this won't pick up a hardware
brightness-key press made while the popup is already open; refresh()
still re-reads on every open, so that's at most a one-show-stale
value, not a persistent one."""
import gi

gi.require_version("Gtk", "3.0")
gi.require_version("GtkLayerShell", "0.1")
from gi.repository import GLib, Gtk, GtkLayerShell

import brightness
from audio_popup import _monitor_reserved_top, _on_scale_motion, _scale_value_from_x

GAP_BELOW_BAR = -12

# Horizontal distance from the screen's right edge to the backlight
# module's position in modules-right. custom/backlight sits exactly
# between custom/bluetooth (BLUETOOTH_ANCHOR_MARGIN_RIGHT = 35) and
# custom/wifi (WIFI_ANCHOR_MARGIN_RIGHT = 10) with nothing else
# between, so -- given the uniform icon spacing in this bar -- the
# midpoint of those two already-tuned-by-eye values lands this one
# too, no separate measurement needed (see AUDIO_ANCHOR_MARGIN_RIGHT
# in audio_popup.py for why this can't be computed analytically from
# first principles instead).
BACKLIGHT_ANCHOR_MARGIN_RIGHT = 22

SLIDER_DEBOUNCE_MS = 80
BRIGHTNESS_MAX = 100


def _apply_margins(window):
    GtkLayerShell.set_margin(window, GtkLayerShell.Edge.TOP, _monitor_reserved_top() + GAP_BELOW_BAR)
    GtkLayerShell.set_margin(window, GtkLayerShell.Edge.RIGHT, BACKLIGHT_ANCHOR_MARGIN_RIGHT)


def _schedule_slider_apply(window, value):
    if window._slider_debounce is not None:
        GLib.source_remove(window._slider_debounce)

    def _apply():
        window._slider_debounce = None
        brightness.set_percent(value)
        return False

    window._slider_debounce = GLib.timeout_add(SLIDER_DEBOUNCE_MS, _apply)


def _on_scale_changed(scale, window):
    _schedule_slider_apply(window, scale.get_value())


def _on_scale_pressed(scale, event, window):
    # See audio_popup.py's _on_scale_pressed for why this is just the
    # position math, with no explicit Gdk device grab.
    window._dragging = True
    scale.set_value(_scale_value_from_x(scale, event.x))
    return True


def _on_scale_released(scale, event, window):
    window._dragging = False
    scale.set_value(_scale_value_from_x(scale, event.x))
    return True


def refresh(window):
    # Recomputed on every show() -- see audio_popup.py's refresh() for
    # why (a startup-ordering race with waybar's own exclusive-zone
    # registration).
    _apply_margins(window)
    if not window._dragging:
        window._scale.set_value(brightness.percent())


def build():
    window = Gtk.Window(type=Gtk.WindowType.TOPLEVEL)
    window.get_style_context().add_class("popup-backlight")
    window.set_decorated(False)

    GtkLayerShell.init_for_window(window)
    GtkLayerShell.set_layer(window, GtkLayerShell.Layer.OVERLAY)
    GtkLayerShell.set_namespace(window, "popup-daemon")
    GtkLayerShell.set_anchor(window, GtkLayerShell.Edge.TOP, True)
    GtkLayerShell.set_anchor(window, GtkLayerShell.Edge.RIGHT, True)
    GtkLayerShell.set_keyboard_mode(window, GtkLayerShell.KeyboardMode.ON_DEMAND)
    _apply_margins(window)

    outer = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=4)
    outer.set_border_width(8)

    title = Gtk.Label(label="Brightness", xalign=0)
    title.get_style_context().add_class("popup-header")
    outer.pack_start(title, False, False, 0)

    scale = Gtk.Scale.new_with_range(Gtk.Orientation.HORIZONTAL, 0, BRIGHTNESS_MAX, 1)
    scale.set_draw_value(False)
    scale.set_size_request(220, -1)
    scale.connect("value-changed", _on_scale_changed, window)
    scale.connect("button-press-event", _on_scale_pressed, window)
    scale.connect("motion-notify-event", _on_scale_motion, window)
    scale.connect("button-release-event", _on_scale_released, window)
    outer.pack_start(scale, False, False, 0)

    window.add(outer)
    window._scale = scale
    window._dragging = False
    window._slider_debounce = None

    return window
