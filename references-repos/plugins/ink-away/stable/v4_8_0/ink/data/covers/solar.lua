-- SolarUI's boards and frames as Ink Away ships them (made by tools/covers/solar.lua).
-- Boards: the plate the name goes on (x, y, w, h on the 480 x 672 cover) and its ink.
-- Frames: the window the drawing goes in (on the 480 x 720 frame cover).
return {
  boards = {
    { key = "solar_verdure", name = "Verdure", file = "solar-verdure.png", plate = { 171, 302, 179, 102 }, ink = "#D8AE52" },
    { key = "solar_tooled", name = "Tooled", file = "solar-tooled.png", plate = { 115, 269, 320, 134 }, ink = "#3A2312" },
    { key = "solar_nasturtium", name = "Nasturtium", file = "solar-nasturtium.png", plate = { 109, 564, 304, 75 }, ink = "#3A3A22" },
    { key = "solar_peacock", name = "Peacock", file = "solar-peacock.png", plate = { 147, 102, 227, 84 }, ink = "#D8AE52" },
    { key = "solar_iris", name = "Iris", file = "solar-iris.png", plate = { 112, 520, 298, 105 }, ink = "#D8AE52" },
    { key = "solar_poppy", name = "Poppy", file = "solar-poppy.png", plate = { 80, 72, 362, 72 }, ink = "#EFE3C8" },
    { key = "solar_dragonfly", name = "Dragonfly", file = "solar-dragonfly.png", plate = { 138, 403, 246, 96 }, ink = "#E6C987" },
    { key = "solar_ginkgo", name = "Ginkgo", file = "solar-ginkgo.png", plate = { 112, 463, 298, 90 }, ink = "#F2D48A" },
  },
  frames = {
    { key = "solar_gilt", name = "Gilt", file = "solar-gilt.png", window = { 53, 53, 374, 614 } },
    { key = "solar_oak", name = "Oak", file = "solar-oak.png", window = { 48, 48, 384, 624 } },
    { key = "solar_iron", name = "Iron and mat", file = "solar-iron.png", window = { 67, 67, 346, 586 } },
    { key = "solar_halo", name = "Halo", file = "solar-halo.png", window = { 58, 58, 364, 604 } },
    { key = "solar_lily", name = "Lily", file = "solar-lily.png", window = { 58, 58, 364, 604 } },
    { key = "solar_peacock", name = "Peacock", file = "solar-peacock.png", window = { 53, 53, 374, 614 } },
    { key = "solar_copper", name = "Copper", file = "solar-copper.png", window = { 48, 48, 384, 624 } },
    { key = "solar_pearl", name = "Pearl", file = "solar-pearl.png", window = { 53, 53, 374, 614 } },
  },
}
