-- Stable 4.8.0 must exercise the public surface API rather than fallback behavior.
require("tests.compatibility_support.inkaway_surface")(assert(os.getenv("PANELSPLUS_COMPATIBILITY_REFERENCE")), true)
