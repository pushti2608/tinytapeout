<!---

This file is used to generate your project datasheet. Please fill in the information below and delete any unused
sections.

You can also include images in this folder and reference them in the markdown. Each image must be less than
512 kb in size, and the combined size of all images must be less than 1 MB.
-->

## How it works

This chip is a tiny programmable protocol engine. Instead of hardwiring one protocol, it runs a short program that sets output pins, waits for exact numbers of clock cycles, and reads input pins. Different programs make the same silicon behave like UART, SPI or I2C.

**Architecture.** A program counter steps through a 16-line program memory. Each line is a 12-bit instruction: 4 bits of opcode and an 8-bit argument. A decoder runs one instruction per clock cycle. `WAIT n` pauses for n extra cycles using a countdown timer, so `WAIT n` takes 1 + n cycles in total. All external inputs pass through a two-flop synchroniser.

**Instruction set.**

| Op | Name | Argument | Effect |
|---|---|---|---|
| 0 | NOP | none | nothing |
| 1 | SET | [2:0] pin, [3] value | output pin = value |
| 2 | WAIT | [7:0] n | pause n extra cycles |
| 3 | JMP | [3:0] address | jump to address |
| 4 | JIF | [3:0] address, [6:4] pin, [7] level | jump if input pin equals level |
| 5 | LDC | [7:0] count | load loop counter |
| 6 | DJNZ | [3:0] address | decrement counter, jump if not zero |
| 7 | LDS | none | shift register = all 8 input pins |
| 8 | OUTB | [2:0] pin | output pin = shift register bit 0, then shift right |
| 9 | INB | [2:0] pin | shift in the input pin as the new top bit |
| 10 | OUTS | none | all 8 outputs = shift register |

**Pins.**

| Pin | Function |
|---|---|
| ui[7:0] | protocol inputs |
| uo[7:0] | protocol outputs (high after reset) |
| uio[0] | program load enable |
| uio[1] | program load data |


## How to test

1. Reset the chip (rst_n low, then high).
2. Load a program by raising uio[0] and clocking in the 12-bit words on uio[1], MSB first.
3. Lower uio[0]. The program starts.

**Example: UART transmit, 8N1, 16 clocks per bit.** Put the byte to send on ui[7:0] and hold it until the program starts. Load these ten words (hex): `700 100 20D 508 800 20D 604 108 20D 309`. The serial output appears on uo[0]: a start bit, 8 data bits (least significant first), and a stop bit. To change the baud rate, change the `20D` (WAIT 13) values. Each bit lasts WAIT + 3 clock cycles.

**Example: receive a byte.** Load `508 900 206 601 A00 305`. The program samples ui[0] every 9 clocks, assembles 8 bits (first bit is the least significant), and shows the result on uo[7:0].

**Verification.** A Verilog testbench loads real programs through the serial loader and checks three things in simulation: UART transmit of 0x41, 0x55 and 0xA3, receive of 0xB2 and 0x3C using INB and OUTS, and a JIF wait-for-pin program. All of these pass.

## External hardware

none
