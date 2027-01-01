// Pin-level test at 50 MHz / 434 clocks per bit. No memory backdoor.
#include "Vuart_system.h"
#include <array>
#include <cstdint>
#include <fstream>
#include <iomanip>
#include <initializer_list>
#include <iostream>
#include <iterator>
#include <sstream>
#include <stdexcept>
#include <string>
#include <vector>
#if VM_TRACE
#include <verilated_vcd_c.h>
#endif

struct Board {
    static constexpr int bit = 434;
    static constexpr unsigned header_bytes = 12, crc_bytes = 4;
    static constexpr unsigned live_base = 0x4000, live_window = 0x10004000;
    static constexpr unsigned live_bytes = 1u << 12;
    Vuart_system dut;
    std::vector<uint8_t> frame;
    std::string output;
    uint64_t cycles = 0;
    unsigned words = 0, ecalls = 0, returns = 0;
    unsigned code_words = 0, frame_words = 0;
    unsigned live_writes = 0, live_reads = 0, live_yields = 0;
    std::array<uint32_t, live_bytes/4> live_code{};
    std::array<bool, live_bytes/4> written{};
    bool loading = false;
    bool entered = false, bad = false;
    bool measuring = false, to_shell = false, to_worker = false;
    unsigned paired = 0;
    int countdown = 0, pos = 0, byte = 0;
#if VM_TRACE
    VerilatedVcdC wave;
    uint64_t through = 0;
#endif
    static uint32_t word_at(const std::vector<uint8_t> &bytes, unsigned offset) {
        uint32_t word = 0;
        for (unsigned i = 0; i < 4; ++i)
            word |= uint32_t(bytes[offset+i]) << (8*i);
        return word;
    }
    void load_frame(const std::string &path, const std::string &version) {
        std::ifstream f(path, std::ios::binary);
        frame.assign(std::istreambuf_iterator<char>(f), {});
        check(frame.size() >= header_bytes + crc_bytes &&
              std::string(frame.begin(), frame.begin()+4) == version,
              "missing or wrong " + version + " frame");
        const unsigned code_size = word_at(frame, 4), data_size = word_at(frame, 8);
        check(code_size == (version == "RV02" ? 16384u : 8192u) && data_size == 8192u &&
              frame.size() == header_bytes + code_size + data_size + crc_bytes,
              "inconsistent " + version + " lengths");
        code_words = code_size / 4;
        frame_words = code_words + data_size / 4;
        entered = false;
        words = 0;
    }
    Board() {
        load_frame("build/uart-check/system.bin", "RV02");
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
            check(!dut.locked && words < frame_words, "write after lock or overflow");
            const bool code = words < code_words;
            const unsigned address = code ? 0x10000000 + 4*words
                                          : 0x2000 + 4*(words-code_words);
            check(dut.app_we == code && dut.data_we != code && dut.addr == address,
                  "wrong download address or bank");
            check(dut.value == word_at(frame, header_bytes + 4*words), "download data mismatch");
            ++words;
        }
        if (dut.locked && (words != frame_words || bad)) check(false, "premature IMEM lock");
        if ((dut.live_load && dut.live_exec) ||
            ((dut.live_exec || dut.live_load) && !dut.locked))
            check(false, "live RAM active in an invalid state");
        // Preserve the reference words of unaffected AP03 banks across LOAD.
        loading = dut.live_load;
        if (dut.live_we) {
            if (!dut.locked || !dut.live_load || dut.live_exec || dut.live_fetch ||
                dut.app_we || dut.data_we || (dut.addr & 3) || dut.addr < live_window ||
                dut.addr >= live_window + live_bytes)
                check(false, "invalid live write");
            const unsigned index = (dut.addr - live_window) / 4;
            live_code[index] = dut.value;
            written[index] = true;
            ++live_writes;
        }
        const bool live_request = dut.live_fetch;
        const unsigned live_index = (dut.pc - live_base) / 4;
        if (live_request && (!dut.locked || !dut.live_exec || dut.live_load || dut.fetch ||
                             (dut.pc & 3) || live_index >= live_code.size()))
            check(false, "invalid live fetch");
        if (dut.trap && dut.service == 6 && dut.trap_pc >= live_base &&
            dut.trap_pc < live_base + live_bytes) ++live_yields;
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
        if ((!bad && !entered && words == frame_words) || (dut.trap && ecalls <= 2)
            || (to_shell && paired == 0)) through = cycles + 900;
        if (cycles < through) wave.dump(cycles*20000);
#endif
        dut.clk = 1; dut.eval();
        // Branches can speculatively fetch past the generated code. Compare
        // only words actually emitted in the current LOAD phase.
        if (live_request && written[live_index]) {
            if (dut.fetched_word != live_code[live_index]) check(false, "live IMEM mismatch");
            ++live_reads;
        }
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
    std::string cmd(const std::string &line, const std::string &match,
                    unsigned limit = 3000000, const std::string &prompt = "tinyos > ") {
        for (auto ch : line + "\r") send(ch);
        auto s = wait_for(prompt, limit);
        std::cout << s << std::flush;
        check(s.find(match) != std::string::npos, "bad reply to " + line);
        return s;
    }
    void ps(std::initializer_list<std::string> names) {
        // Validate all five columns, independent of padding for alignment.
        auto text = cmd("ps", std::to_string(names.size()) + "/4 used");
        std::istringstream lines(text);
        std::string line;
        bool header = false;
        unsigned count = 0;
        while (std::getline(lines, line)) {
            std::istringstream row(line);
            std::string name, state;
            if (line.find("PID") != std::string::npos) {
                std::string pid, runs, yields;
                row >> pid >> name >> state >> runs >> yields;
                header = pid == "PID" && name == "NAME" && state == "STATE" &&
                         runs == "RUNS" && yields == "YIELDS";
                continue;
            }
            unsigned pid, runs, yields;
            if (!(row >> pid >> name >> state >> runs >> yields)) continue;
            check(header && count < names.size() && pid == count &&
                  name == names.begin()[count] && (pid || state == "RUNNING"),
                  "wrong task row: " + line);
            ++count;
        }
        check(count == names.size(), "missing task rows");
    }
    void test_shell() {
        cmd("version", "TinyOS Live v1.5");
        cmd("help", "appinfo", 6000000);
        auto apps = cmd("apps", "blink");
        for (auto name : {"swsort", "rider"})
            check(apps.find(name) != std::string::npos, "missing built-in task");
        check(apps.find("prime") == std::string::npos, "compute program still built in");
        cmd("fib 30", "EINVAL");
        cmd("slots", "SLOTS 7");
        auto hint = cmd("restatr", "EINVAL");
        check(hint.find("restart", hint.find("EINVAL")) != std::string::npos, "missing typo hint");
        load_program("fib", 2);
        load_program("sort", 1);
        cmd("echo hello TinyOS", "\r\nhello TinyOS\r\n");
        cmd("uptime", "\r\nUptime ");
        auto timed = cmd("time fib 30", "\r\n832040\r\nTime ");
        std::istringstream duration(timed.substr(timed.find("Time ") + 5));
        unsigned ticks, micros;
        std::string units, suffix;
        char open;
        check((duration >> ticks >> units >> open >> micros >> suffix) &&
              ticks > 0 && units == "cycles" && open == '(' && suffix == "us)" &&
              micros == ticks / 50, "invalid 50 MHz time conversion");
        cmd("time sort 9 3 7 1", "\r\n1 3 7 9\r\nTime ");
        cmd("kill shell", "EPERM");
        ps({"shell"});
    }
    void check_matmul(const std::string &line, const std::string &expected) {
        auto reply = cmd("time " + line, "\r\n" + expected + "\r\nCompute: ");
        std::istringstream stats(reply.substr(reply.find("Compute: ")));
        std::string label, unit, total, suffix;
        uint64_t compute, elapsed;
        check((stats >> label >> compute >> unit >> total >> elapsed >> suffix) &&
              unit == "cycles" && total == "Time" && suffix == "cycles" &&
              compute > 0 && elapsed > compute, "bad matmul timing window");
    }
    void test_apps() {
        cmd("fib 30", "832040\r\n");
        cmd("fib 47", "2971215073\r\n");
        cmd("fib 48", "EINVAL");
        cmd("fib 3x", "EINVAL");
        load_program("prime", 2);
        cmd("prime 1000", "168\r\n", 50000000);
        cmd("sort 9 3 7 1", "1 3 7 9\r\n");
        load_program("matmul", 0);
        cmd("matmul", "19 22\r\n43 50\r\nCompute: ");
        check_matmul("matmul 1234 5678", "19 22\r\n43 50");
        check_matmul("matmul 2 1234 5678", "19 22\r\n43 50");
        check_matmul("matmul 2 2 2 1234 5678", "19 22\r\n43 50");
        cmd("matmul 1001 9876", "9 8\r\n7 6\r\n");
        cmd("matmul 2 3 2 1,-2,3,4,5,6 7,8,9,10,11,12", "22 24\r\n139 154\r\n");
        check_matmul("matmul 1 2 1 1,-2 3,4", "-5");
        cmd("matmul 1 -2147483648 -1", "\r\n-2147483648\r\n");
        cmd("prime 300 2", "EINVAL");
        cmd("prime 1000001", "EINVAL");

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
        check(done.find("[PID 2] prime: 168\r\n") != std::string::npos,
              "missing asynchronous prime result");
        wait_for("[PID 2] prime exit 0\r\n");
        wait_for("tinyos > ");
        cmd("kill 2", "ESRCH");
        ps({"shell", "rider"});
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
    void load_program(const std::string &name, unsigned bank, bool corrupt = false, bool keep = false) {
        auto packet = packet_for(name, true);
        if (corrupt) packet[32] ^= 1;
        unsigned writes = live_writes;
        bool ok = transfer(packet, 15000000, "load " + std::to_string(bank) + " " + name + (keep ? " keep" : ""));
        check(ok != corrupt, "AP03 wrong upload status");
        if (corrupt) return;
        unsigned start = bank == 0 ? 0 : bank == 1 ? 512 : 768;
        check(live_writes - writes == (bank == 0 ? 512 : 256), "bad AP03 write bounds");
        for (unsigned j = 0; j < word_at(packet, 4)/4; ++j)
            check(live_code[start+j] == word_at(packet, 32+4*j), "AP03 wrong destination");
    }
    void test_banks() {
        cmd("prime 1000000 &", "PID 1");
        cmd("slots", "SLOTS 3");
        cmd("load 2", "EBUSY");
        cmd("load 1 prime", "EBUSY");
        unsigned yields = live_yields;
        load_program("matmul", 0, true);
        check(dut.live_exec, "sibling CRC failure stopped live RAM");
        load_program("matmul", 0);
        cmd("time matmul", "19 22\r\n43 50\r\nCompute: ");
        check(live_yields > yields, "prime did not resume after transfer");
        ps({"shell", "prime"});
        load_program("hold", 1);
        cmd("hold &", "PID 2");
        load_program("probe", 0);
        cmd("time probe ok x", "\r\nprobe -42 1 ok x %\r\nTime ");
        cmd("probe once y", "\r\nprobe -42 1 once y %\r\n");
        cmd("probe wait keep &", "PID 3");
        ps({"shell", "prime", "hold", "probe"});
        cmd("slots", "SLOTS 0");
        cmd("load", "EBUSY");
        cmd("restart probe", "PID 3");
        cmd("kill hold", "OK");
        cmd("restart probe", "PID 2");
        ps({"shell", "prime", "probe"});
        cmd("kill probe", "OK");
        cmd("kill prime", "OK");
        cmd("slots", "SLOTS 7");
        std::cout << "PASS AP03 concurrent prime + matmul, three users, restart, CRC isolation" << std::endl;
    }
    bool transfer(const std::vector<uint8_t> &packet, unsigned timeout = 15000000,
                  const std::string &request = "load") {
        cmd(request, "APP READY\r\n", 3000000, "APP READY\r\n");
        run(bit);
        for (auto b : packet) send(b);
        auto reply = wait_for("tinyos > ", timeout);
        std::cout << reply << std::flush;
        check(dut.locked && !dut.live_load, "unexpected live handoff");
        const bool ok = reply.find("APP OK\r\n") != std::string::npos;
        const bool error = reply.find("EIO") != std::string::npos;
        check(ok != error, "missing or ambiguous live upload status");
        return ok;
    }
    std::vector<uint8_t> packet_for(const std::string &name, bool banked = false) {
        std::ifstream f("build/uart-check/" + name + ".app", std::ios::binary);
        std::vector<uint8_t> packet(std::istreambuf_iterator<char>(f), {});
        const bool legacy = name == "legacy";
        const unsigned payload = legacy ? 16 : 32;
        check(packet.size() >= payload &&
              std::string(packet.begin(), packet.begin()+4) == (legacy ? "AP01" : banked ? "AP03" : "AP02"),
              "missing live packet " + name);
        const unsigned code = word_at(packet, 4), data = word_at(packet, 8);
        check(code >= 4 && !(code & 3) && code <= live_bytes && data <= 2048 &&
              packet.size() == payload + code + data, "inconsistent live lengths");
        return packet;
    }
    void load_app(const std::string &name, bool corrupt = false) {
        auto packet = packet_for(name);
        const unsigned payload = name == "legacy" ? 16 : 32;
        const unsigned code = word_at(packet, 4), data = word_at(packet, 8);
        if (corrupt) packet[payload] ^= 1;
        const unsigned writes = live_writes;
        const bool ok = transfer(packet);
        if (corrupt) {
            check(!ok && !dut.live_exec && live_writes > writes, "bad CRC left executable code");
            cmd("appinfo", "No app");
            return;
        }
        check(ok && dut.live_exec && live_writes > writes, "live image not committed");
        for (unsigned i = 0; i < code/4; ++i)
            check(written[i] && live_code[i] == word_at(packet, payload + 4*i),
                  "wrong text in live IMEM");
        std::ostringstream meta;
        meta << "app code=" << code << " data=" << data << " CRC32=0x"
             << std::uppercase << std::hex << std::setw(8) << std::setfill('0')
             << word_at(packet, 12) << " ready name=" << (name == "legacy" ? "app" : name);
        cmd("appinfo", meta.str());
    }
    void run_result(const std::string &name, int value, bool alias = false) {
        const unsigned before = live_reads;
        cmd("run " + (alias ? "app" : name), "PID 2");
        auto done = wait_for("tinyos > ", 5000000);
        std::cout << done << std::flush;
        check(live_reads > before && done.find("[PID 2] " + name + " exit " +
              std::to_string(value) + "\r\n") != std::string::npos,
              "wrong live result or missing asynchronous notice");
        cmd("kill 2", "ESRCH");
    }
    void test_bad_headers() {
        // Invalid ABI, unknown device, and malformed name all fail before
        // the first write. A failed header must leave the old slot runnable.
        const auto packet = packet_for("sum");
        const unsigned writes = live_writes;
        for (auto offset : {16u, 17u, 18u}) {
            auto bad_header = packet;
            bad_header[offset] = 0xff;
            check(!transfer(bad_header) && dut.live_exec && live_writes == writes,
                  "rejected header modified an existing image");
        }
        cmd("appinfo", "ready name=state");
        run_result("state", 42);

        // A byte timeout immediately before and after the first 32-bit store.
        auto partial = packet;
        partial.resize(32 + 3);
        check(!transfer(partial, 60000000) && dut.live_exec && live_writes == writes,
              "short first word invalidated previous app");
        run_result("state", 42);
        partial.push_back(packet[35]);
        check(!transfer(partial, 60000000) && !dut.live_exec && live_writes == writes + 1,
              "partial write did not invalidate executable state");
        cmd("run app", "EINVAL");
        load_app("state");

        // A valid, differently spelled name still has to match the CRC.
        const unsigned updated = live_writes;
        auto tampered = packet;
        tampered[18] = 'x';
        check(!transfer(tampered) && !dut.live_exec && live_writes > updated,
              "metadata tampering accepted");
        cmd("appinfo", "No app");
    }
    void test_dice() {
        dut.btn = 0;
        load_app("dice");
        cmd("run dice", "EBUSY");  // Blink already owns LED.
        ps({"shell", "blink"});
        cmd("kill blink", "OK");
        cmd("run swsort", "PID 1");
        cmd("run app", "EBUSY");   // SEG blocked, LED must remain free.
        cmd("led 0xAAAA", "OK");
        cmd("kill swsort", "OK");
        cmd("run dice", "PID 1");
        ps({"shell", "dice"});
        auto gpio = cmd("gpio", "LED: dice (PID 1)");
        check(gpio.find("SEG: dice (PID 1)") != std::string::npos, "missing dice owner");
        cmd("run blink", "EBUSY");
        cmd("run swsort", "EBUSY");
        cmd("led 0x1234", "EBUSY");
        dut.btn = 2;
        auto notice = wait_for("tinyos > ", 3000000);
        std::cout << notice << std::flush;
        const unsigned face = dut.display;
        check(face >= 1 && face <= 6 && dut.led == ((1u << face)-1) &&
              notice.find("[PID 1] dice: " + std::to_string(face) + "\r\n") != std::string::npos,
              "dice message and outputs disagree");
        dut.btn = 0;
        cmd("kill dice", "OK");
        check(!dut.led && !dut.display, "dice retained devices after kill");
        cmd("run rider", "PID 1");
        cmd("kill rider", "OK");
    }
    void test_kept() {
        // test_dice left an idle, full-area image. No AP03 may displace it.
        cmd("slots dice", "BANKS 0 0 1 7");
        cmd("load 2 fib keep", "EBUSY");
        cmd("unload app", "OK");
        check(!dut.live_exec, "last unload left code executable");
        cmd("unload dice", "ESRCH");
        cmd("unload blink", "EINVAL");
        cmd("slots fib", "BANKS 7 7 0 0");
        load_program("fib", 2, false, true);
        cmd("load 1 fib keep", "EBUSY");
        cmd("slots fib", "BANKS 3 3 4 4");
        load_program("hold", 1, false, true);
        load_program("matmul", 0, false, true);
        cmd("slots", "SLOTS 0");
        cmd("slots hold", "BANKS 0 0 2 7");
        cmd("appinfo", "keep ready name=fib");
        cmd("load 1 sort keep", "EBUSY");
        cmd("hold &", "PID 1");
        cmd("unload hold", "EBUSY");
        cmd("load", "EBUSY");
        cmd("kill hold", "OK");
        cmd("unload hold", "OK");
        cmd("slots fib", "BANKS 2 2 4 5");
        cmd("fib 10", "55\r\n");
        cmd("matmul", "19 22\r\n43 50");
        load_program("sort", 1, false, true);
        cmd("sort 9 3 7 1", "1 3 7 9");
        cmd("unload app", "OK");
        cmd("sort 9 3 7 1", "EINVAL");
        cmd("app", "19 22\r\n43 50");  // active alias fell back to bank 0
        load_app("sum");
        cmd("fib 10", "EINVAL");
        cmd("slots sum", "BANKS 0 0 1 7");
        cmd("unload sum", "OK");
        load_app("legacy");
        cmd("unload app", "OK");
        cmd("appinfo", "No app");
        cmd("slots", "SLOTS 7");
        std::cout << "PASS kept AP03 x3, unload/reuse, busy protection, full-area switch" << std::endl;
    }
    void test_live() {
        cmd("run blink", "PID 1");
        if (!dut.live_exec) {
            cmd("appinfo", "No app");
            auto hint = cmd("run app", "EINVAL");
            check(hint.find("load <path>") != std::string::npos, "missing load hint");
        }
        load_app("legacy");
        run_result("app", 55);
        load_app("sum");
        run_result("sum", 55);
        run_result("sum", 55, true);  // Stable alias for the same named image.
        load_app("state");
        cmd("run sum", "EINVAL");
        run_result("state", 42);
        run_result("state", 42);  // Reinitialize both writable data and BSS.
        test_bad_headers();
        load_app("state");
        load_app("sum", true);
        const unsigned before = live_reads;
        cmd("run app", "EINVAL");
        check(live_reads == before, "ran stale code");

        load_app("wait");
        const unsigned committed = live_writes, yields = live_yields;
        cmd("run app", "PID 2");
        ps({"shell", "blink", "wait"});
        check(live_reads > before && live_yields > yields, "loop did not yield");
        cmd("restart wait", "PID 2");
        cmd("run swsort", "PID 3");
        ps({"shell", "blink", "wait", "swsort"});
        cmd("slots", "SLOTS 0");
        cmd("kill sort", "OK");
        auto busy = cmd("load", "EBUSY");
        check(busy.find("APP READY") == std::string::npos && dut.live_exec &&
              live_writes == committed, "overwrote running code");
        cmd("kill wait", "OK");
        const unsigned stopped = live_reads;
        ps({"shell", "blink"});
        check(live_reads == stopped && dut.locked, "failed to stop app independently");
        load_app("sum");
        run_result("sum", 55);
        test_dice();
        test_kept();
        std::cout << "PASS AP01/AP02 names, sum=55, state=42 twice, header and first-word timeout boundaries, CRC, "
                  << "yield, busy, kill, dice ownership, reload, writes="
                  << live_writes
                  << " reads=" << live_reads << " yields=" << live_yields << std::endl;
    }
    void test(bool negative, bool live_only) {
        run(8); dut.rst = 0;
        wait_for("READY\r\n");
        if (negative) {
            bad = true;
            const unsigned corrupt = header_bytes + 4*code_words;
            frame[corrupt] ^= 1;
            for (auto b : frame) send(b);
            wait_for("\x15");
            check(words == frame_words && !dut.locked && !entered, "executed bad frame");
            wait_for("READY\r\n", 13000000);
            frame[corrupt] ^= 1;
            words = 0; bad = false;
        }
        for (auto b : frame) send(b);
        auto boot = wait_for("tinyos > ");
        check(entered && boot.find("TinyOS Live v1.5") != std::string::npos, "wrong Shell");
        if (live_only) {
            test_live();
            std::cout << "PASS UART system (live only), cycles=" << cycles << std::endl;
            return;
        }
        test_shell();
        cmd("run blink", "PID 1");
        cmd("run sort", "PID 2");
        ps({"shell", "blink", "swsort"});
        cmd("restart blink", "PID 1");
        auto gpio = cmd("gpio", "LED: blink (PID 1)");
        check(gpio.find("SEG: swsort (PID 2)") != std::string::npos, "missing SEG owner");
        check(dut.led == 0xffff && dut.display == 0xa372, "initial outputs");
        dut.btn = 1; run(1400000);
        check(dut.display == 0x237a, "ascending sort");
        dut.btn = 12; run(1400000);
        check(dut.display == 0xa732, "right priority/descending sort");
        dut.btn = 0; run(1400000);
        check(dut.display == 0xa732, "direction lost");
        dut.btn = 4; run(1400000);
        check(dut.display == 0x237a, "left key");
        auto busy = cmd("led 0x1234", "EBUSY");
        check(busy.find("blink") != std::string::npos && busy.find("kill 1") != std::string::npos,
              "missing LED owner or recovery hint");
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
        test_banks();
        test_live();
        for (auto c : std::string("reboot\r")) send(c);
        wait_for("Rebooting\r\nREADY\r\n");
        check(!dut.locked && !dut.live_load && !dut.live_exec && !dut.led && !dut.display,
              "reset failed");
        load_frame("build/uart-check/led.bin", "RV01");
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
        bool negative = false, live_only = false;
        for (int i = 1; i < argc; ++i) {
            if (std::string(argv[i]) == "--bad-crc") negative = true;
            if (std::string(argv[i]) == "--live-only") live_only = true;
        }
        b.test(negative, live_only);
    } catch (const std::exception &e) {
        std::cerr << e.what() << std::endl;
        return 1;
    }
    return 0;
}
