#include <cstdint>
#include <iostream>
#include <string>
#include <vector>

struct Test {
    std::string name;
    uint64_t instructions;
    uint64_t raw_stalls;
    uint64_t redirects;
    uint64_t timing_extra;
    std::string note;
};

static uint64_t wcet(const Test& t) {
    // Calibrated against the current four-stage RTL using the 10-iteration
    // decrement-loop test: 3 cycles total fill/drain overhead.
    return t.instructions + 3 + t.raw_stalls + 2 * t.redirects + t.timing_extra;
}

int main() {
    const std::vector<Test> tests = {
        {"A: independent operations", 5, 1, 0, 0,
         "One RAW stall: LDI R2 immediately precedes the first ADD."},
        {"B: RAW dependency chain", 6, 3, 0, 0,
         "Three adjacent producer-consumer pairs."},
        {"C: nested loops (2 x 3)", 21, 10, 5, 0,
         "Five taken back-edges; ten RAW stalls."},
        {"D: CALL / RET", 4, 0, 2, 0,
         "CALL and RET each redirect and flush two younger slots."},
        {"E: DELAY 5", 3, 1, 0, 5,
         "One LDI-to-DELAY RAW stall and five extra countdown cycles."},
        {"F: WAIT_PIN timeout 20", 3, 1, 0, 20,
         "Worst case: WAIT_HIGH remains false until timeout expires."}
    };

    std::cout << "WCET estimates for current processor RTL\n";
    std::cout << "Formula: dynamic instructions + 3 + RAW + 2*redirects + timing extra\n\n";

    for (const auto& t : tests) {
        std::cout << t.name << '\n'
                  << "  Dynamic instructions : " << t.instructions << '\n'
                  << "  RAW stall cycles     : " << t.raw_stalls << '\n'
                  << "  Taken redirects      : " << t.redirects << '\n'
                  << "  Redirect penalty     : " << 2 * t.redirects << '\n'
                  << "  Timing extra cycles  : " << t.timing_extra << '\n'
                  << "  Pipeline overhead    : 3\n"
                  << "  WCET estimate        : " << wcet(t) << " cycles\n"
                  << "  Note                 : " << t.note << "\n\n";
    }

    std::cout << "NOTE: These are hand-analysed reference programs, not a general assembler/CFG parser.\n";
    std::cout << "Compare against tb_wcet_suite.sv; RTL measurements are authoritative.\n";
    return 0;
}
