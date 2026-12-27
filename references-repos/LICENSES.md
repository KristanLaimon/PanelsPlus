# Stable reference builds — licenses and attribution

Each project under `plugins/` retains its own license.

The MIT license at the root of PanelsPlus does not relicense third-party code or assets.

This index supplements those files; it does not replace them.


| Directory | Project / upstream | License and notices |
| --- | --- | --- |
| `plugins/magnifier/stable/v0_3_0/` | [Magnifier](https://github.com/Craftwork2720/magnifier.koplugin), Craftwork2720 | [AGPL-3.0](plugins/magnifier/stable/v0_3_0/LICENSE); bundled icon notice in [assets/LICENSE-lucide.txt](plugins/magnifier/stable/v0_3_0/assets/LICENSE-lucide.txt) |
| `plugins/ink-away/stable/v4_5_4/` | [Ink Away](https://github.com/EmirErtorer/ink-away.koplugin), Emir Devlet Ertörer | [MIT](plugins/ink-away/stable/v4_5_4/LICENSE); additional asset and third-party notices in [NOTICE.md](plugins/ink-away/stable/v4_5_4/NOTICE.md) |
| `plugins/ink-away/stable/v4_8_0/` | [Ink Away](https://github.com/EmirErtorer/ink-away.koplugin), Emir Devlet Ertörer | [MIT](plugins/ink-away/stable/v4_8_0/LICENSE); additional asset and third-party notices in [NOTICE.md](plugins/ink-away/stable/v4_8_0/NOTICE.md) |
| `plugins/livelight/stable/v1_2_0/` | [LiveLight](https://github.com/ironicsans/livelight.koplugin), David Friedman | AGPL-3.0-only per upstream package.json; [full license](plugins/livelight/LICENSE), retained separately because the release ZIP omits it |
| `plugins/kobo/stable/v0_4_1/` | [kobo.koplugin](https://github.com/OGKevin/kobo.koplugin), OGKevin | GNU General Public License, version 3; [full license](plugins/kobo/stable/v0_4_1/LICENSE) |
| `plugins/meguru/stable/v1_7_1/` | [Meguru](https://github.com/Craftwork2720/meguru), Craftwork2720 | AGPL-3.0-or-later, as declared in its source headers; [full license](plugins/meguru/stable/v1_7_1/LICENSE) |
| `plugins/meguru/stable/v1_7_1/libs/` | [derainbowify.koplugin](https://github.com/Euphoriyy/derainbowify.koplugin), version 0.0.12, per the bundled README | GPL-3.0; [full license](plugins/meguru/stable/v1_7_1/libs/LICENSE) and [provenance](plugins/meguru/stable/v1_7_1/libs/README.md) |
| `plugins/meguru/stable/v1_8_10/` | [Meguru](https://github.com/Craftwork2720/meguru), Craftwork2720 | AGPL-3.0-or-later; [full license](plugins/meguru/stable/v1_8_10/LICENSE) |
| `plugins/meguru/stable/v1_8_10/libs/` | [derainbowify.koplugin](https://github.com/Euphoriyy/derainbowify.koplugin), version 0.0.12, per the bundled README | GPL-3.0; [full license](plugins/meguru/stable/v1_8_10/libs/LICENSE) and [provenance](plugins/meguru/stable/v1_8_10/libs/README.md) |
| `plugins/meguru/stable/v1_10_1/` | [Meguru](https://github.com/Craftwork2720/meguru), Craftwork2720 | AGPL-3.0-or-later; [full license](plugins/meguru/stable/v1_10_1/LICENSE) |
| `plugins/meguru/stable/v1_10_1/libs/` | [derainbowify.koplugin](https://github.com/Euphoriyy/derainbowify.koplugin), version 0.0.12, per the bundled README | GPL-3.0; [full license](plugins/meguru/stable/v1_10_1/libs/LICENSE) and [provenance](plugins/meguru/stable/v1_10_1/libs/README.md) |


## Redistribution notes

Kobo's complete GPLv3 text is already included in its `LICENSE`. Preserve that
file and the original notices when redistributing its source. The copyright
line for the Free Software Foundation in that file concerns the license text;
it is not an attribution for the plugin's code.

Meguru's `libs/` contains compiled `.so` libraries. Before redistributing those
binaries, verify that recipients can obtain the complete corresponding source,
including the scripts needed to build them, under GPLv3 section 6. The bundled
README identifies upstream version 0.0.12, but that reference alone does not
establish that the complete matching source and a compliant delivery method are
available. This index does not certify that requirement as satisfied.

Keeping independent projects together as references does not by itself change
their licenses. Copying or adapting their code into another project requires a
separate review of the applicable license terms.

## Ink Away MIT notice (retained attribution)

MIT License

Copyright (c) 2026 Emir Devlet Ertörer (@EmirErtorer)

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.

---


