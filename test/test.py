# SPDX-License-Identifier: Apache-2.0
#
# Tests for the protocol emulator. They only touch the chip's external pins,
# so the same file runs on the RTL and on the gate-level netlist.
#
#   uio[0] = program load enable, uio[1] = program load data (MSB first)
#   ui[7:0] = protocol inputs, uo[7:0] = protocol outputs

import random

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles

# ---- programs (12-bit words, see docs/info.md) ----
UART_TX = [0x700, 0x100, 0x20D, 0x508, 0x800, 0x20D, 0x604, 0x108, 0x20D, 0x309]
RECEIVE = [0x508, 0x900, 0x206, 0x601, 0xA00, 0x305]
WAIT_FOR_PIN = [0x490, 0x102, 0x302]

BIT_CLOCKS = 16  # UART_TX uses WAIT 13, so each bit lasts 13 + 3 clocks


async def start(dut):
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    dut.ena.value = 1
    dut.ui_in.value = 0xFF
    dut.uio_in.value = 0
    dut.rst_n.value = 0
    # Hold reset long enough to flush the unknown (X) startup values that a
    # gate-level simulation begins with, as the Tiny Tapeout template does.
    await ClockCycles(dut.clk, 10)
    dut.rst_n.value = 1
    await ClockCycles(dut.clk, 5)


async def load_program(dut, words):
    """Send 12-bit words through the serial loader, MSB first."""
    for word in words:
        for i in range(11, -1, -1):
            dut.uio_in.value = 0b01 | (((word >> i) & 1) << 1)  # LOAD_EN + data
            await ClockCycles(dut.clk, 1)
    dut.uio_in.value = 0  # LOAD_EN low: the program starts running


async def send_uart_byte(dut, data):
    """Run the UART program and return (byte seen on uo[0], stop bit level)."""
    dut.ui_in.value = data
    await load_program(dut, UART_TX)
    for _ in range(200):  # wait for the start bit
        await ClockCycles(dut.clk, 1)
        if int(dut.uo_out.value) & 1 == 0:
            break
    else:
        raise AssertionError("no start bit seen on uo[0]")
    await ClockCycles(dut.clk, BIT_CLOCKS + BIT_CLOCKS // 2)  # middle of data bit 0
    seen = 0
    for k in range(8):
        seen |= (int(dut.uo_out.value) & 1) << k
        await ClockCycles(dut.clk, BIT_CLOCKS)
    stop = int(dut.uo_out.value) & 1
    return seen, stop


@cocotb.test()
async def test_idle_high_after_reset(dut):
    await start(dut)
    # No program has been loaded, so the chip must stay idle with outputs high.
    await ClockCycles(dut.clk, 30)
    out = dut.uo_out.value
    assert out.is_resolvable, f"uo_out has unknown bits: {out}"
    assert int(out) == 0xFF, f"outputs should idle high after reset, got {out}"
    oe = dut.uio_oe.value
    assert oe.is_resolvable and int(oe) == 0, f"uio pins are all inputs, got {oe}"


@cocotb.test()
async def test_uart_transmit(dut):
    await start(dut)
    for data in (0x41, 0x55, 0xA3):
        dut.rst_n.value = 0
        await ClockCycles(dut.clk, 3)
        dut.rst_n.value = 1
        seen, stop = await send_uart_byte(dut, data)
        assert stop == 1, f"stop bit low for 0x{data:02X}"
        assert seen == data, f"sent 0x{data:02X}, saw 0x{seen:02X}"


@cocotb.test()
async def test_uart_transmit_random(dut):
    await start(dut)
    rng = random.Random(2026)
    for _ in range(8):
        data = rng.randrange(256)
        dut.rst_n.value = 0
        await ClockCycles(dut.clk, 3)
        dut.rst_n.value = 1
        seen, stop = await send_uart_byte(dut, data)
        assert stop == 1
        assert seen == data, f"sent 0x{data:02X}, saw 0x{seen:02X}"


@cocotb.test()
async def test_receive_byte(dut):
    await start(dut)
    for data in (0xB2, 0x3C, 0x01, 0xFE):
        dut.rst_n.value = 0
        await ClockCycles(dut.clk, 3)
        dut.rst_n.value = 1
        dut.ui_in.value = 0xFF
        await load_program(dut, RECEIVE)
        for j in range(8):  # least significant bit first, 9 clocks per bit
            dut.ui_in.value = 0xFE | ((data >> j) & 1)
            await ClockCycles(dut.clk, 9)
        dut.ui_in.value = 0xFF
        await ClockCycles(dut.clk, 10)
        assert int(dut.uo_out.value) == data, (
            f"sent 0x{data:02X}, got 0x{int(dut.uo_out.value):02X}"
        )


@cocotb.test()
async def test_wait_for_pin(dut):
    await start(dut)
    dut.ui_in.value = 0xFF
    await load_program(dut, WAIT_FOR_PIN)
    await ClockCycles(dut.clk, 20)
    assert (int(dut.uo_out.value) >> 2) & 1 == 1, "moved on while the pin was high"
    dut.ui_in.value = 0xFD  # ui[1] goes low
    await ClockCycles(dut.clk, 10)
    assert (int(dut.uo_out.value) >> 2) & 1 == 0, "did not move on after the pin fell"


@cocotb.test()
async def test_loading_holds_outputs_high(dut):
    await start(dut)
    await load_program(dut, UART_TX)
    await ClockCycles(dut.clk, 5)
    dut.uio_in.value = 0b01  # raise LOAD_EN again: engine stops, outputs idle high
    await ClockCycles(dut.clk, 6)
    assert int(dut.uo_out.value) == 0xFF
