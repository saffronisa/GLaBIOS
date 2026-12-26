# GLaBIOS for Saffron — FROZEN

**This firmware is frozen (2026-12-26).** It is no longer developed. Yardland's default
firmware is now the FPI firmware (`../fpi`, `fpi-yardland.rom`), whose CSM reproduces the
GLaBIOS interface: the INT services, the BIOS Data Area, the low-memory layout, the CMOS
settings block and the boot entry table (`../docs/bios.md`).

GLaBIOS stays as the **reference**:

- Yardland runs its BIOS tests against both ROMs. The `*_glabios` ctests (`test_bios_console_glabios`,
  `test_bios_int_glabios`, `test_dos_boot_glabios`) boot `bios.bin` with the symbols from
  `bios.lst`; the plain test names run the FPI firmware.
- Behaviour questions about the CSM are settled by what GLaBIOS does.

To run it in Yardland: `yardland -bios ../GLaBIOS/bios.bin` (or `file = ../GLaBIOS/bios.bin`
in the `[bios]` section of `machine.ini`). Build: `make` (vasm, `bios.bin` + `bios.lst`).

Do not change the sources. Fixes and new features go into the FPI firmware.
