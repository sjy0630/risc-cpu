// Pin-level test at 50 MHz / 434 clocks per bit. No memory backdoor.
#include "Vuart_system.h"
#include <cstdint>
#include <fstream>
#include <iostream>
#include <stdexcept>
#include <string>
#include <vector>
#if VM_TRACE
#include <verilated_vcd_c.h>
#endif

struct Board {
    static constexpr int bit = 434;
    Vuart_system dut;
    std::vector<uint8_t> frame;
    std::string output;
    uint64_t cycles = 0;
    unsigned words = 0, ecalls = 0, returns = 0;
    bool entered = false, bad = false;
    bool measuring = false, to_shell = false, to_worker = false;
    unsigned paired = 0;
    int countdown = 0, pos = 0, byte = 0;
#if VM_TRACE
    VerilatedVcdC wave;
    uint64_t through = 0;
#endif
    Board() {
        std::ifstream f("build/uart-check/system.bin", std::ios::binary);
        frame.assign(std::istreambuf_iterator<char>(f), {});
        check(frame.size() == 16400, "missing RV01 frame");
        dut.rst = 1; dut.rx = 1; dut.btn = 0;
#if VM_TRACE
        Verilated::traceEverOn(true);
        dut.trace(&wave, 20);
        wave.open("build/uart-check/boot-trap.vcd");
#endif
    }
    ~Board() {
        dut.final();
#if VM_TRACE
        wave.close();
#endif
    }
    void check(bool ok, const std::string &msg) {
        if (!ok) throw std::runtime_error(msg + " at cycle " + std::to_string(cycles)
                                          + ", RX=" + output);
    }
    void tick() {
        dut.clk = 0; dut.eval();
        if (dut.app_we || (!dut.locked && dut.data_we)) {
            check(!dut.locked && words < 4096, "write after lock or overflow");
            unsigned base = words < 2048 ? 0x10000000 : 0x2000;
            check(dut.addr == base + 4 * (words % 2048), "wrong download address");
            unsigned val = 0;
            for (unsigned i = 0; i < 4; ++i)
                val |= unsigned(frame[12+4*words+i]) << (8*i);
            check(dut.value == val, "download data mismatch");
            ++words;
        }
        if (dut.locked && (words != 4096 || bad)) check(false, "premature IMEM lock");
        if (dut.fetch && !entered) {
            check(!bad && dut.locked && dut.pc == 0 && output.find('\x06') != std::string::npos,
                  "invalid entry or missing ACK");
            entered = true;
            std::cout << "Boot -> PC=0 cycles=" << cycles << " writes=" << words << std::endl;
        }
        ecalls += dut.trap;
        returns += dut.ret;
        if (measuring && dut.trap && dut.service == 6 && dut.sp > 0x3000) {
            check(!to_shell && !to_worker && dut.sp <= 0x3400, "unexpected worker");
            to_shell = true;
        }
        if (measuring && dut.ret && to_shell) {
            check(dut.sp > 0x2c00 && dut.sp <= 0x3000, "worker did not yield to Shell");
            to_shell = false;
            to_worker = true;
        } else if (measuring && dut.ret && to_worker) {
            check(dut.sp > 0x3000 && dut.sp <= 0x3400, "Shell did not yield back");
            to_worker = false;
            ++paired;
        }
#if VM_TRACE
        // 1 ps VCD precision. Include final bytes, lock, ACK, first two calls
        // and one worker/Shell round trip, omitting idle stretches.
        if ((!bad && !entered && words == 4096) || (dut.trap && ecalls <= 2)
            || (to_shell && paired == 0)) through = cycles + 900;
        if (cycles < through) wave.dump(cycles*20000);
#endif
        dut.clk = 1; dut.eval();
#if VM_TRACE
        if (cycles < through) wave.dump(cycles*20000+10000);
#endif
        ++cycles;
        if (!dut.rst && dut.halted) check(false, "unexpected CPU halt");
        // Sample each transmitted data bit at its center, including during RX.
        if (!countdown) {
            if (!dut.tx) {
                countdown = bit + bit/2;
                pos = byte = 0;
            }
        } else if (--countdown == 0) {
            if (pos < 8) {
                byte |= dut.tx << pos++;
                countdown = bit;
            } else {
                check(dut.tx, "invalid stop bit");
                output.push_back(static_cast<char>(byte));
            }
        }
    }
    void run(unsigned n) { while (n--) tick(); }
    void send(unsigned b) {
        dut.rx = 0; run(bit);
        for (int i = 0; i < 8; ++i) { dut.rx = (b >> i) & 1; run(bit); }
        dut.rx = 1; run(bit);
    }
    std::string wait_for(const std::string &s, unsigned limit = 3000000) {
        for (unsigned j = 0; j < limit; j += 100) {
            size_t i = output.find(s);
            if (i != std::string::npos) {
                auto part = output.substr(0, i+s.size());
                output.erase(0, part.size());
                return part;
            }
            run(100);
        }
        check(false, "timeout waiting for " + s);
        return {};
    }
    void cmd(const std::string &line, const std::string &match, unsigned limit = 3000000) {
        for (auto ch : line + "\r") send(ch);
        auto s = wait_for("tinyos > ", limit);
        std::cout << s << std::flush;
        check(s.find(match) != std::string::npos, "bad reply to " + line);
    }
    void test_apps() {
        cmd("fib 30", "832040\r\n");
        cmd("fib 47", "2971215073\r\n");
        cmd("fib 48", "EINVAL");
        cmd("fib 3x", "EINVAL");
        cmd("prime 1000", "168\r\n", 50000000);
        cmd("sort 9 3 7 1", "1 3 7 9\r\n");
        cmd("matmul", "19 22\r\n43 50\r\nCycles: ");
        cmd("matmul 1001 9876", "9 8\r\n7 6\r\n");
        cmd("run prime 300 2", "EINVAL");
        cmd("run prime 1000001", "EINVAL");

        dut.btn = 0;
        cmd("run rider", "PID 1");
        cmd("run blink", "EBUSY");
        cmd("run sort", "EBUSY");
        cmd("led 0xAAAA", "EBUSY");
        cmd("bench switch", "EBUSY");
        // The wrapper's A372 input enables SW1 only among SW0..2.
        // Accept any phase, but require exactly two mirror-image bits.
        auto mirror = [](unsigned mask) {
            for (unsigned i = 0; i < 8; ++i)
                if (mask == ((1u << i) | (1u << (15-i)))) return true;
            return false;
        };
        check(dut.display == 0xcafe && mirror(dut.led), "Rider start");
        dut.btn = 1; run(1400000);
        unsigned paused = dut.led;
        check(mirror(paused) && dut.display == paused, "Rider pause");
        dut.btn = 0; run(1400000);

        // A new prompt must appear first. No input, including a newline, may
        // be necessary for the worker's completion to reach a blocked Shell.
        cmd("run prime 1000", "PID 2");
        auto done = wait_for("tinyos > ", 50000000);
        std::cout << done << std::flush;
        check(done.find("[PID 2] prime 1000 = 168\r\n") != std::string::npos,
              "missing asynchronous prime result");
        cmd("kill 2", "ESRCH");
        cmd("ps", "1 rider ");
        check(dut.led == paused && dut.display == paused, "lost paused lamp pattern");
        dut.btn = 1; run(1400000);
        check(dut.display == 0xcafe, "Rider resume");
        dut.btn = 0;
        // Allow the 200 ms step and scheduling overhead, stop at first move.
        for (unsigned n = 0; n < 12000000 && dut.led == paused; n += 100) run(100);
        check(dut.led != paused && mirror(dut.led), "Rider did not move");
        cmd("kill 1", "OK");
        check(!dut.led && !dut.display, "Rider retained LED or SEG");
    }
    void test(bool negative) {
        run(8); dut.rst = 0;
        wait_for("READY\r\n");
        if (negative) {
            bad = true;
            frame[8204] ^= 1;
            for (auto b : frame) send(b);
            wait_for("\x15");
            check(words == 4096 && !dut.locked && !entered, "executed bad frame");
            wait_for("READY\r\n", 13000000);
            frame[8204] ^= 1;
            words = 0; bad = false;
        }
        for (auto b : frame) send(b);
        auto boot = wait_for("tinyos > ");
        check(entered && boot.find("TinyOS") != std::string::npos, "no Shell");
        cmd("run blink", "PID 1");
        cmd("run sort", "PID 2");
        cmd("ps", "2 sort ");
        check(dut.led == 0xffff && dut.display == 0xa372, "initial outputs");
        dut.btn = 1; run(1400000);
        check(dut.display == 0x237a, "ascending sort");
        dut.btn = 12; run(1400000);
        check(dut.display == 0xa732, "right priority/descending sort");
        dut.btn = 0; run(1400000);
        check(dut.display == 0xa732, "direction lost");
        dut.btn = 4; run(1400000);
        check(dut.display == 0x237a, "left key");
        cmd("led 0x1234", "EBUSY");
        cmd("run rider", "EBUSY");
        cmd("kill 1", "OK");
        check(!dut.led && dut.display == 0x237a, "device ownership");
        cmd("run rider", "EBUSY");
        cmd("kill 2", "OK");
        check(!dut.display, "SEG not released");
        measuring = true;
        cmd("bench switch", "N=64 K=128");
        measuring = false;
        check(paired == 5*64+4, "expected 320 timed and four between-round pairs");
        std::cout << "Verified " << paired << " worker/Shell round trips" << std::endl;
        test_apps();
        for (auto c : std::string("reboot\r")) send(c);
        wait_for("Rebooting\r\nREADY\r\n");
        check(!dut.locked && !dut.led && !dut.display, "reset failed");
        std::ifstream f("build/uart-check/led.bin", std::ios::binary);
        frame.assign(std::istreambuf_iterator<char>(f), {});
        check(frame.size()==16400, "missing LED frame");
        entered = false;
        words = 0;
        for (auto b : frame) send(b);
        run(20000);
        check(entered && dut.led == 0xa55a, "second image did not run");
        dut.rst = 1; run(10); dut.rst = 0;
        wait_for("READY\r\n");
        check(!dut.locked && !dut.led, "BTNC reset failed");
        std::cout << "PASS UART system, A372/237A/A732, reboot, cycles=" << cycles
                  << " traps=" << ecalls << " mret=" << returns << std::endl;
    }
};

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    try {
        Board b;
        b.test(argc > 1 && std::string(argv[1]) == "--bad-crc");
    } catch (const std::exception &e) {
        std::cerr << e.what() << std::endl;
        return 1;
    }
    return 0;
}
