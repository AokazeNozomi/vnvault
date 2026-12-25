"""Observe two marker pixels in the isolated X11 handoff fixture."""

import ctypes
import subprocess
import sys
import time


def bind(library, name, result, *arguments):
    function = getattr(library, name)
    function.restype = result
    function.argtypes = arguments
    return function


def observe(window):
    x11 = ctypes.CDLL("libX11.so.6")
    ptr = ctypes.c_void_p
    ulong = ctypes.c_ulong
    uint = ctypes.c_uint
    integer = ctypes.c_int
    open_display = bind(x11, "XOpenDisplay", ptr, ctypes.c_char_p)
    close_display = bind(x11, "XCloseDisplay", integer, ptr)
    get_image = bind(
        x11, "XGetImage", ptr, ptr, ulong, integer, integer,
        uint, uint, ulong, integer,
    )
    get_pixel = bind(x11, "XGetPixel", ulong, ptr, integer, integer)
    destroy = bind(x11, "XDestroyImage", integer, ptr)
    display = open_display(None)
    if not display:
        raise RuntimeError("Missing isolated X11 display")

    def marker(x):
        # Read a single pixel well inside the fixture's rectangle. Allow
        # for H.264 color conversion and reject neutral or undecoded frames.
        image = get_image(display, window, x, 315, 1, 1, ulong(-1), 2)
        if not image:
            raise RuntimeError("Cannot sample the probe window")
        try:
            pixel = get_pixel(image, 0, 0)
        finally:
            destroy(image)
        red, green, blue = (pixel >> shift & 255 for shift in (16, 8, 0))
        if red > 175 and green < 140 and blue < 150:
            return "red"
        if red < 130 and green > 145 and blue > 160:
            return "cyan"
        return None

    def await_markers(right, seconds):
        deadline = time.monotonic() + seconds
        while time.monotonic() < deadline:
            if (marker(250), marker(1000)) == ("red", right):
                return
            time.sleep(0.04)
        raise RuntimeError("Expected handoff markers never appeared")

    try:
        # Windows already sent a click. Seeing both markers red on arrival
        # would miss the transition and cannot count as a successful handoff.
        await_markers("cyan", 18)
        time.sleep(0.3)
        active = subprocess.check_output(["xdotool", "getactivewindow"])
        if int(active) != window:
            raise RuntimeError("The probe lost focus")
        subprocess.run(["xdotool", "key", "--delay", "80", "space"], check=True)
        await_markers("red", 9)
    finally:
        close_display(display)


if __name__ == "__main__":
    observe(int(sys.argv[1]))
