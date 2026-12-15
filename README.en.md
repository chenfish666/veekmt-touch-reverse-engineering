# FPGA Driver for the VEEK-MT Touchscreen (Reverse-Engineered)

[繁體中文](README.md) | **English**

Reads touch coordinates from the Terasic **VEEK-MT** capacitive touchscreen on a **DE2-115** board in plain Verilog, without the vendor IP.
The touch controller (Cypress CY8CTMG120-56) runs custom Terasic firmware with no public protocol description, so the protocol was worked out by experimenting on the bus.

![Touchscreen running on the board](demo.gif)

*Recording of the DE2-115 + VEEK-MT with touch working.*

The detailed documents are in Traditional Chinese; this page summarizes what you need to use the code.

---

## Why

Touch on the VEEK-MT normally depends on Terasic's IP core. In this project that was not an option:

- The driver file at hand was corrupted.
- The official IP is encrypted and its license had expired.
- The only working design on the board existed as a bitstream, which cannot be turned back into Verilog.
- The touch chip runs Terasic's own firmware, and its I2C protocol is not published.

So the I2C master was written from scratch and the protocol was found by testing hypotheses on real hardware.

## What is here

| If you want to… | Go to |
|---|---|
| Get touch working on your own DE2-115 + VEEK-MT | [`rtl/`](rtl/): two drop-in Verilog modules; see [rtl/README.md](rtl/README.md) for wiring (Chinese, with a Verilog example) |
| Write your own driver for an MCU, Linux or another FPGA | [Protocol spec](docs/觸控晶片_I2C介面規格書_逆向工程版.md) (Chinese): registers, read sequence, coordinate decoding and measured test vectors, each marked as measured or inferred |
| See how the protocol was found | [Debugging log](docs/觸控螢幕從零到成功的工程之旅.md) (Chinese): v1 to v24, including the dead ends |

## What it takes to read coordinates

These are the conditions under which coordinates read reliably. All were verified on the board unless noted.

| Item | Finding |
|---|---|
| I2C address (7-bit) | **0x08** (0x10 write / 0x11 read on the wire). The handoff notes said 0x24, which was wrong; 0x08 was found by scanning every address from the FPGA. |
| SCL speed | About **1 kHz**. 100 kHz is unstable; 4 kHz finds the address but corrupts the later bytes of a coordinate read. |
| SCL drive | Must be **open-drain** with **clock-stretching** support: the chip holds SCL low after its address, and the master has to wait. Coordinates that follow the finger first appeared in v19, when SCL changed from push-pull to open-drain. |
| Read sequence | Write register pointer 0x00, read 9 bytes, then write `rx0 ^ 0x80` back to register 0 as an acknowledgement. Without the acknowledgement the chip stops updating after a while (only partly confirmed; see spec §5.2). |
| Coordinates | Big-endian: `X = {rx3, rx4}`, `Y = {rx5, rx6}`. Measured range: X ≈ 49–755, Y ≈ 33–408. |
| Finger present | Use the **INT pin** (low = touching), not the coordinates: the chip keeps the last coordinate after release. |
| Chip stuck | Reprogramming the FPGA does not reset the touch chip. **Power-cycle the board.** |

No external pull-up resistors are needed: the on-board TXS0104 level shifter plus the FPGA's weak internal pull-ups are enough at 1 kHz.

## Quick start

1. Add [`rtl/i2c_touch_config.v`](rtl/i2c_touch_config.v) and [`rtl/TOUCH_DETECT.v`](rtl/TOUCH_DETECT.v) to your Quartus project.
2. In your top level, declare the touch SCL pin as **`inout`**, not `output`; the driver reads SCL back to detect clock stretching.
3. Wire them as in [rtl/README.md](rtl/README.md): coordinates come out of `oREG_X1` / `oREG_Y1`, and finger presence out of `TOUCH_DETECT`'s `oTOUCH_detect`.
4. After programming, **power-cycle the board once** so the touch chip starts clean.

To check the bus timing without a board, run the included testbench with Icarus Verilog:

```bash
iverilog -o tb sim/tb_i2c_timing.v rtl/i2c_touch_config.v && vvp tb
# transaction: 141.0 ms, 138 SCL clocks, avg SCL = 979 Hz, update rate = 7.1 /s
```

## Limitations

- **Tested on one board only.** Behaviour depends on Terasic's firmware in the chip; CY8CTMG120 modules from elsewhere may differ.
- **Single touch only.** The multi-touch format was not decoded; `oREG_X2` / `oREG_Y2` are always 0.
- **About 7 updates per second.** At 1 kHz, one read plus acknowledgement takes about 141 ms (simulation above; clock stretching makes it slower). Fine for taps, not for handwriting.
- **Raw coordinates, not pixels.** Y only reached about 408 of 480 in measurements. Convert to pixels yourself if you need to.
- **No top-level design.** The top level (camera display, graphics) belongs to the course framework and is not included; only the author's own modules are.

## Tools

- Hardware: Terasic DE2-115 (Cyclone IV EP4CE115F29, 50 MHz) + VEEK-MT (800×480 capacitive touch)
- Software: Quartus with its built-in SignalTap logic analyzer; no external logic analyzer or oscilloscope
- Debugging: board switches to select test conditions, seven-segment displays and LEDs to show values, SignalTap for waveforms

## AI collaboration

The project was directed by the author with help from an AI (Anthropic Claude) for hypotheses, Verilog drafts and waveform analysis. All hardware experiments, measurements and final verification were done by the author on the board. Several AI suggestions were overturned by measurement (for example, adding external pull-ups and following the official cyttsp boot sequence); these are recorded in the debugging log.

## License and IP

- The Verilog, documents and measurements here are the author's own work, released under the [MIT License](LICENSE).
- This is independent, interoperability-oriented reverse engineering based on observing the bus. The repo contains **no** Terasic encrypted IP, vendor firmware, vendor manual content or third-party bitstreams.
