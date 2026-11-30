# Probing the original RC759 Mikro-Logo

The scanned manual is the project's authority, but it does not spell out
every edge case. When a behaviour is unclear, run the original RC759
Mikro-Logo in an emulator and probe it. This document records the PCE
setup used for the editor probes, including how the first-procedure-only
and `MESSAGE i PROCEDURE : LINE` behaviour was established.

Do not commit the RC759 ROM or the original disk images to this
repository. Keep them in a scratch directory outside the checkout.

## What you need

- [PCE](http://www.hampa.ch/pub/pce/pce-0.2.2.tar.gz) 0.2.2 or later.
  The `pce-rc759` monitor build is enough; no display is required.
- An RC759 ROM image (`rc759-1-2.1.rom`). It is available from the
  emulator pages linked at <https://rc700.dk/emulator.php>.
- A bootable Concurrent CP/M distribution disk. The probes below use
  `RC759_Distributionssystem_v2.3_Disk1.img.bz2` from
  <https://rc700.dk/software.php?name=RC759_Distributionssystem_v2.3>.
- A MikroLogo disk. The easiest image is
  `RC759_MikroLogo_v1.1.img.bz2` from
  <https://rc700.dk/software.php?name=RC759_MikroLogo_v1.1>. The v1.2
  image from the RC759 archive at <http://public.roug.org/IMDfiles/RC759/>
  works too, but IMD images need converting to a raw PCE image.

The rc700 `.img.bz2` images already contain the RC759 geometry header and
PCE's `type = "auto"` disk driver recognises them. If you use an IMD
image, convert it to 77 cylinders × 2 heads × 8 sectors of 1024 bytes
before mounting it.

## Build PCE

```sh
mkdir -p /tmp/rc759-probe
cd /tmp/rc759-probe
curl -LO http://www.hampa.ch/pub/pce/pce-0.2.2.tar.gz
tar xzf pce-0.2.2.tar.gz
cd pce-0.2.2
./configure \
  --disable-sdl --without-x \
  --disable-macplus --disable-sim405 --disable-sim6502 \
  --disable-sims32 --disable-simarm
make -j4
```

`--disable-sdl` is not a recognised option in 0.2.2; configure warns
about it and falls back to the `null` terminal, which is what the
monitor probes use. The resulting binary is
`src/arch/rc759/pce-rc759`.

For an interactive window instead, build PCE with its SDL or X11
terminal and the matching development libraries (`./configure
--with-sdl` or `--with-x`). The boot and probe steps are the same; the
monitor recipe below is for reproducing observations without a display.

## Prepare the disks and configuration

```sh
mkdir -p /tmp/rc759-probe/run/rom
cd /tmp/rc759-probe/run
cp ../pce-0.2.2/src/arch/rc759/pce-rc759 .
cp /path/to/rc759-1-2.1.rom rom/
bunzip2 -c /path/to/RC759_Distributionssystem_v2.3_Disk1.img.bz2 \
  > fd0.img
bunzip2 -c /path/to/RC759_MikroLogo_v1.1.img.bz2 > fd1.img
```

Use `fd0.img` for the boot/system disk and `fd1.img` for MikroLogo. A
minimal `pce-rc759.cfg` is:

```ini
path = "rom"

system {
        clock = 6000000
        alt_mem_size = 0
        nvm = "nvm.dat"
        sanitize_nvm = 1
}

video {
        mono = 0
        hires = 0
        min_h = 0
}

ram {
        address = 0
        size = 256K
}

ram {
        address = 0xd0000
        size = 32K
}

rom {
        address = 0xf0000
        size = 64K
}

load {
        format = "binary"
        address = 0xf8000
        file = "rc759-1-2.1.rom"
}

terminal {
        driver = "null"
}

speaker {
        driver = "null"
}

disk {
        drive = 0
        type = "auto"
        file = "fd0.img"
        optional = 1
}

disk {
        drive = 1
        type = "auto"
        file = "fd1.img"
        optional = 1
}
```

Start it with:

```sh
./pce-rc759 -c pce-rc759.cfg
```

PCE opens its monitor with the prompt `-`. `g` runs the emulated machine
until the next break; `Ctrl-C`/`SIGINT` stops it and returns to the
monitor. `h` lists the monitor commands.

## Boot to the CP/M prompt

The exact timings depend on the host, but the monitor commands are
deterministic. A convenient loop is: run with `g`, wait, stop with
`SIGINT`, then capture the screen with:

```text
m term.screenshot boot.ppm
```

Convert the PPM with ImageMagick (`magick boot.ppm boot.png`) and inspect
it. After a short self-test the RC759 bootloader shows its `SELECT:`
prompt.

At that prompt, choose drive A by pressing Shift+A and then releasing
both keys:

```text
key ShiftLeft
key a
key -a
key -ShiftLeft
g
```

The system disk boots Concurrent CP/M and starts the Piccoline
installation/configuration menu. Press ESC, then answer the prompt
`Ok at vende tilbage til TMP? (j/n)` with `j` and Return:

```text
key ESC
key -ESC
key ShiftLeft
key j
key -j
key -ShiftLeft
key Return
key -Return
g
```

You should now see the `A>` prompt.

Before starting MikroLogo, install the screen graphics driver. At `A>`
type:

```text
GRAPHICS
```

The probe used the distribution disk's `GRAPHICS.CMD`, which installs
GSX-86 and `DD759H1.SYS`. Without this step the original LOGO reports
`Grafik ikke installeret`.

## Start MikroLogo from drive B

With a normal PCE terminal and a keyboard, type:

```text
B:
LOGO
```

If you are driving PCE only through the monitor, the `key` command does
not expose a reliable colon key for the RC759 layout. Add a CP/M submit
file to the boot disk instead and run it from A:

```text
SUBMIT GO
```

where `GO.SUB` contains:

```text
B:
LOGO
```

See [Appendix A](#appendix-a-add-gosub-to-a-raw-disk-image) for a small
image-patching script. The script keeps the boot/system disk intact and
adds the file in a free CP/M allocation block.

MikroLogo should now show its `LOGO>` prompt. Useful keys:

- `F5` — `LÆR`, a fresh 21-line editor page prefilled with `begynd `.
- `F3` — `hvilke`, list the defined procedures.
- Return on the last editor line — A4, compile and save.
- `ESC` — abandon the editor.

The monitor has no obvious key name for the editor's physical A4 key.
Return on the last line is the documented A4 equivalent and works well
for probes.

## Probe recipes

The first-procedure-only result below was checked with both the v1.1 and
v1.2 disks; the error-context probes used v1.2.

### A4 compiles only the first procedure

Open `LÆR` with F5 and enter:

```logo
begynd x
slut
begynd y
slut
```

Press Return enough times to reach the last page line and trigger A4.
The screen returns to `LOGO>` with no error. Press F3; the listing shows
only:

```text
begynd x
```

The original compiler stops at the first top-level `slut` and silently
ignores everything after it. Trailing `begynd … slut` blocks and command
lines are not part of the procedure.

### Translation errors name the procedure and line

An unclosed loop:

```logo
begynd z
gentag 2
slut
```

A4 reports in the top line:

```text
Fejl i løkke i z : slut
```

A missing argument:

```logo
begynd q
frem
slut
```

A4 reports:

```text
Navn eller tal mangler i q : frem
```

The format is `MESSAGE i PROCEDURE : LINE`, with the names and source
line as typed. This is the original's implementation of manual E.2.1,
which requires the procedure name and offending sentence to be printed
with a translation error.

Header-level translation errors use the same suffix when the procedure
name is available. A page with seven parameters, for example:

```logo
begynd x a b c d e f g
slut
```

reports:

```text
Højst 6 parametre i x : begynd x a b c d e f g
```

`Fejl i begynd` has no valid name to report and is shown bare.

## Monitor notes

- `key NAME` presses a key; `key -NAME` releases it. Key names are in
  `src/drivers/video/keys.c` (`a`, `Return`, `F5`, `ESC`, `ShiftLeft`,
  `Space`, `Minus`, …).
- `m term.screenshot FILE.ppm` writes the current screen buffer. The
  null terminal still maintains the buffer, so screenshots work without
  a display.
- `d ADDR COUNT` dumps memory; `save` can write a memory range to a
  file (see the monitor's `h` output). This is useful when the screen
  text is easier to parse than an image.
- The monitor prompt is a bare `-`. If you automate with `pexpect` or a
  similar tool, do not match the first `-` in mixed monitor output; use
  a newline-anchored prompt or fixed waits between commands.
- The RC759 editor is modal and keeps its page while the emulator is
  stopped; a screenshot taken after stopping does not disturb it.

## Appendix A: add GO.SUB to a raw disk image

The CP/M-86 disks used here have 77 cylinders, 2 heads and 8 sectors of
1024 bytes, a directory at offset `0x8000`, and 2048-byte allocation
blocks numbered from `0x8000`. The directory occupies blocks 0–7, so
file data starts at block 8. The following script adds `GO.SUB` to a
copy of the boot disk. It assumes the first free directory entry and
uses the first block after the highest allocated one.

```python
from pathlib import Path

src = Path("fd0.img")
dst = Path("fd0-go.img")
data = bytearray(src.read_bytes())

DIRECTORY = 0x8000
BLOCK_SIZE = 2048
content = b"B:\r\nLOGO\r\n"

used = set()
free_entry = None
for offset in range(0, 0x4000, 32):
    entry = data[DIRECTORY + offset:DIRECTORY + offset + 32]
    if entry[0] == 0xE5:
        if free_entry is None:
            free_entry = offset
        continue
    if entry[0] > 16:
        continue
    for n in range(8):
        block = int.from_bytes(entry[16 + 2 * n:18 + 2 * n], "little")
        if block:
            used.add(block)

if free_entry is None:
    raise SystemExit("no free directory entry")
free_block = max(used) + 1

file_offset = DIRECTORY + free_block * BLOCK_SIZE
record = content + b"\x1a" * (128 - len(content))
data[file_offset:file_offset + 128] = record

entry = bytearray(32)
entry[0] = 0
entry[1:9] = b"GO      "
entry[9:12] = b"SUB"
entry[15] = 1
entry[16:18] = free_block.to_bytes(2, "little")
data[DIRECTORY + free_entry:DIRECTORY + free_entry + 32] = entry

dst.write_bytes(data)
```

Use the resulting `fd0-go.img` as drive 0, boot to `A>`, run `GRAPHICS`,
then `SUBMIT GO`. The submit file switches to B: and starts LOGO. This
also avoids depending on a particular terminal's colon key mapping.
