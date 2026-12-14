# PinPlan for SketchUp

Plan the electrical connections between your modeled parts in SketchUp. You give each part
its pin names (sensors, MCU boards, DIP chips, switches…) and connect pins with lines. The
lines **follow the parts when you move them**.

PinPlan is a planning aid and doesn't route wires. It shows *what* connects to *what*, so
you can lay out the real wiring afterwards.

Tested with SketchUp 2024 on Windows. It needs SketchUp 2023 or newer, because it uses the Overlays API.

## Features

- **Pin Tool:** click pins and holes on a part to name them.
  - Clicks snap to the centre of round legs and holes.
  - Shift+click adds the next pin number.
  - **R** adds a whole row of pins at once, such as one side of a DIP chip or a header strip.
  - The pinout is stored on the component definition, so every copy of the part shares it.
- **Connect Tool:** click pin → pin to connect them; clicks keep chaining from the last pin.
  - Connected pins form nets.
  - GND and VCC/5V/3V3 nets are named and coloured automatically.
  - Hover a pin to highlight its net.
  - Hover a line and press Delete to remove it.
- **Live overlay:** pin markers, labels and connection lines are redrawn every frame, including while the Move tool is running.
- **Manager window:**
  - the selected part's pin list, with renaming and pin types
  - a box for pasting pin names straight from a datasheet
  - the list of nets, with rename and colour
  - display settings
- **Export netlist** as CSV.
- Every change can be undone.
- A built-in **Uninstall** command, which helps because unsigned extensions can't be removed from Extension Manager.

### Pin types

| Type | Colour | For |
|---|---|---|
| signal | blue | digital I/O, buttons, LEDs, reset/enable |
| power | red | VCC, VDD, VIN, 5V, 3V3, VBAT |
| ground | dark grey | GND, VSS, 0V |
| analog | purple | ADC inputs, analog outputs |
| bus | orange | I2C, SPI, UART lines |
| nc | light grey | not-connected pins |
| other | green | crystal, antenna, mechanical lugs, … |

## Install

1. Download `PinPlan.rbz` from the [Releases](../../releases) page.
2. In SketchUp, open **Extensions → Extension Manager → Install Extension** and choose the file.
3. The **PinPlan** toolbar and the **Extensions → PinPlan** menu appear.

If SketchUp refuses the extension, set **Extension Manager → ⚙ → Loading Policy** to *Unrestricted*. PinPlan is not signed.

## Quick start

1. Select a part and start the **Pin Tool**. Click each pin and name it, or Shift+click to number the pins quickly. Then paste the real names in the Manager.
2. Start the **Connect Tool**. Click a pin, then the pin it should connect to.
3. Move your parts around. The lines follow them.
4. Give your parts instance names in Entity Info (U1, R3, SW1…) so that labels and the netlist are easy to read.

## Building the .rbz yourself

An `.rbz` is a zip file. Zip the **contents** of `src/` (`dave_pinplan.rb` and the
`dave_pinplan` folder at the top level of the zip, not inside an extra `src` folder). Then
rename the file to `PinPlan.rbz`.

## License

MIT, see [LICENSE](LICENSE).

---

*Built with the help of Claude (Anthropic)*
