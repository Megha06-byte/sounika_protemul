#include <cstdint>
#include <iostream>
#include <sstream>
#include <string>
#include <unordered_set>
#include <vector>

using namespace std;

// Small WCET-analysis ISA.
// Extend this enum and the decoder together when adding more instructions.
enum Op {
    LDI,
    SUB,
    JNZ,
    JMP,
    CALL,
    RET,
    DELAY,
    WAIT_PIN,
    NOP,
    HALT
};

struct Instr {
    Op op;
    int rd  = 0;
    int rs1 = 0;
    int rs2 = 0;
    int imm = 0;
};

struct Program {
    vector<Instr> code;
};

enum class AnalysisStatus {
    FINITE,
    UNBOUNDED,
    UNKNOWN,
    INVALID
};

struct WCETResult {
    AnalysisStatus status = AnalysisStatus::UNKNOWN;
    uint64_t dynamic_instructions = 0;
    uint64_t raw_stalls = 0;
    uint64_t taken_redirects = 0;
    uint64_t timing_active_cycles = 0;
    uint64_t timing_instructions = 0;
    uint64_t timing_extra_cycles = 0;
    uint64_t branch_penalty = 0;
    uint64_t pipeline_overhead = 3;
    uint64_t wcet_cycles = 0;
    string message;
};

static constexpr size_t NUM_REGS = 8;
static constexpr size_t RETURN_STACK_DEPTH = 8;
static constexpr uint64_t MAX_STEPS = 1'000'000;

// The current RTL timing model has N+1 active cycles for DELAY N
// and for a WAIT_PIN that consumes its complete timeout T.
// The extra cost beyond the instruction's normal one-cycle cost is N or T.
static bool writes_reg(const Instr& x) {
    return x.op == LDI || x.op == SUB;
}

static bool reads_reg(const Instr& x, int r) {
    switch (x.op) {
        case SUB:
            return x.rs1 == r || x.rs2 == r;

        case JNZ:
        case DELAY:
        case WAIT_PIN:
            return x.rs1 == r;

        default:
            return false;
    }
}

static bool valid_reg(int r) {
    return r >= 0 && r < static_cast<int>(NUM_REGS);
}

static string state_key(
    int pc,
    const uint16_t regs[NUM_REGS],
    const vector<int>& return_stack,
    bool have_previous,
    const Instr& previous
) {
    // Include all architectural state that can affect future execution.
    // The previous instruction is included because it affects RAW counting.
    ostringstream out;
    out << pc << '|';
    for (size_t i = 0; i < NUM_REGS; ++i)
        out << regs[i] << ',';

    out << '|';
    for (int address : return_stack)
        out << address << ',';

    out << '|' << have_previous;
    if (have_previous)
        out << '|' << static_cast<int>(previous.op) << ',' << previous.rd;

    return out.str();
}

static WCETResult analyze_program(
    const Program& program,
    uint64_t max_steps = MAX_STEPS
) {
    WCETResult result;
    const auto& code = program.code;

    if (code.empty()) {
        result.status = AnalysisStatus::INVALID;
        result.message = "Program is empty.";
        return result;
    }

    uint16_t regs[NUM_REGS] = {};
    vector<int> return_stack;
    unordered_set<string> visited_states;

    int pc = 0;
    bool have_previous = false;
    Instr previous{NOP, 0, 0, 0, 0};
    bool halted = false;

    while (!halted) {
        if (result.dynamic_instructions >= max_steps) {
            result.status = AnalysisStatus::UNKNOWN;
            result.message =
                "Analysis step limit reached; this is not proof of an unbounded loop.";
            return result;
        }

        if (pc < 0 || pc >= static_cast<int>(code.size())) {
            result.status = AnalysisStatus::INVALID;
            result.message =
                "Control flow left the program without executing HALT.";
            return result;
        }

        const string key = state_key(
            pc, regs, return_stack, have_previous, previous
        );

        if (!visited_states.insert(key).second) {
            result.status = AnalysisStatus::UNBOUNDED;
            result.message =
                "A previously visited execution state repeated; execution will loop.";
            return result;
        }

        const Instr x = code[pc];
        const int current_pc = pc;
        int next_pc = pc + 1;
        bool taken_redirect = false;

        // Count one RAW stall for an immediately preceding dynamic
        // instruction that writes a register consumed by this instruction.
        if (have_previous && writes_reg(previous) &&
            valid_reg(previous.rd) && reads_reg(x, previous.rd)) {
            result.raw_stalls++;
        }

        // Every instruction, including HALT and timing instructions,
        // contributes its normal one-cycle instruction cost.
        result.dynamic_instructions++;

        switch (x.op) {
            case LDI:
                if (!valid_reg(x.rd)) {
                    result.status = AnalysisStatus::INVALID;
                    result.message = "LDI has an invalid destination register.";
                    return result;
                }
                regs[x.rd] = static_cast<uint16_t>(x.imm);
                break;

            case SUB:
                if (!valid_reg(x.rd) || !valid_reg(x.rs1) ||
                    !valid_reg(x.rs2)) {
                    result.status = AnalysisStatus::INVALID;
                    result.message = "SUB has an invalid register index.";
                    return result;
                }
                // Match the RTL's 16-bit wraparound behavior.
                regs[x.rd] = static_cast<uint16_t>(
                    regs[x.rs1] - regs[x.rs2]
                );
                break;

            case JNZ:
                if (!valid_reg(x.rs1)) {
                    result.status = AnalysisStatus::INVALID;
                    result.message = "JNZ has an invalid source register.";
                    return result;
                }
                if (regs[x.rs1] != 0) {
                    if (x.imm < 0 || x.imm >= static_cast<int>(code.size())) {
                        result.status = AnalysisStatus::INVALID;
                        result.message = "JNZ target is outside the program.";
                        return result;
                    }
                    next_pc = x.imm;
                    taken_redirect = true;
                }
                break;

            case JMP:
                if (x.imm < 0 || x.imm >= static_cast<int>(code.size())) {
                    result.status = AnalysisStatus::INVALID;
                    result.message = "JMP target is outside the program.";
                    return result;
                }
                next_pc = x.imm;
                taken_redirect = true;
                break;

            case CALL:
                if (x.imm < 0 || x.imm >= static_cast<int>(code.size())) {
                    result.status = AnalysisStatus::INVALID;
                    result.message = "CALL target is outside the program.";
                    return result;
                }
                if (return_stack.size() >= RETURN_STACK_DEPTH) {
                    result.status = AnalysisStatus::INVALID;
                    result.message = "CALL exceeds the hardware return-stack depth.";
                    return result;
                }
                return_stack.push_back(current_pc + 1);
                next_pc = x.imm;
                taken_redirect = true;
                break;

            case RET:
                if (return_stack.empty()) {
                    result.status = AnalysisStatus::INVALID;
                    result.message = "RET encountered with an empty return stack.";
                    return result;
                }
                next_pc = return_stack.back();
                return_stack.pop_back();
                taken_redirect = true;
                break;

            case DELAY: {
                if (!valid_reg(x.rs1)) {
                    result.status = AnalysisStatus::INVALID;
                    result.message = "DELAY has an invalid duration register.";
                    return result;
                }

                const uint64_t duration = regs[x.rs1];
                result.timing_instructions++;
                result.timing_active_cycles += duration + 1;
                result.timing_extra_cycles += duration;
                break;
            }

            case WAIT_PIN: {
                if (!valid_reg(x.rs1)) {
                    result.status = AnalysisStatus::INVALID;
                    result.message = "WAIT_PIN has an invalid timeout register.";
                    return result;
                }

                const uint64_t timeout = regs[x.rs1];

                // In this ISA/RTL contract, timeout 0 means wait forever.
                // For WCET, no finite completion bound can be claimed.
                if (timeout == 0) {
                    result.status = AnalysisStatus::UNBOUNDED;
                    result.message =
                        "WAIT_PIN has a zero (indefinite) timeout.";
                    return result;
                }

                // Worst case assumes the pin condition does not become true
                // before timeout. The RTL consumes timeout+1 active cycles.
                result.timing_instructions++;
                result.timing_active_cycles += timeout + 1;
                result.timing_extra_cycles += timeout;
                break;
            }

            case NOP:
                break;

            case HALT:
                halted = true;
                break;

            default:
                result.status = AnalysisStatus::INVALID;
                result.message = "Unsupported opcode.";
                return result;
        }

        if (taken_redirect)
            result.taken_redirects++;

        previous = x;
        have_previous = true;

        if (!halted)
            pc = next_pc;
    }

    result.branch_penalty = 2 * result.taken_redirects;
    result.wcet_cycles =
        result.dynamic_instructions +
        result.pipeline_overhead +
        result.raw_stalls +
        result.branch_penalty +
        result.timing_extra_cycles;

    result.status = AnalysisStatus::FINITE;
    result.message = "Finite WCET calculated.";
    return result;
}

static const char* status_name(AnalysisStatus status) {
    switch (status) {
        case AnalysisStatus::FINITE:    return "FINITE";
        case AnalysisStatus::UNBOUNDED: return "UNBOUNDED";
        case AnalysisStatus::UNKNOWN:   return "UNKNOWN";
        case AnalysisStatus::INVALID:   return "INVALID";
    }
    return "UNKNOWN";
}

static void print_report(const WCETResult& r) {
    cout << "\n========== WCET REPORT ==========\n";
    cout << "Analysis status       : " << status_name(r.status) << '\n';
    cout << "Dynamic instructions  : " << r.dynamic_instructions << '\n';
    cout << "RAW stall cycles      : " << r.raw_stalls << '\n';
    cout << "Taken redirects       : " << r.taken_redirects << '\n';
    cout << "Branch penalty        : " << r.branch_penalty << '\n';
    cout << "Timing instructions   : " << r.timing_instructions << '\n';
    cout << "Timing active cycles  : " << r.timing_active_cycles << '\n';
    cout << "Timing extra cycles   : " << r.timing_extra_cycles << '\n';
    cout << "Pipeline overhead     : " << r.pipeline_overhead << '\n';

    if (r.status == AnalysisStatus::FINITE)
        cout << "Estimated WCET        : " << r.wcet_cycles << " cycles\n";
    else
        cout << "Estimated WCET        : unavailable\n";

    cout << "Message               : " << r.message << '\n';
    cout << "=================================\n";
}

int main() {
    // Example: R1 counts down from 10 to 0.
    // The loop executes SUB and JNZ ten times.
    Program program{
        {
            {LDI, 1, 0, 0, 10},  // R1 = 10
            {LDI, 2, 0, 0, 1},   // R2 = 1
            {SUB, 1, 1, 2, 0},   // LOOP: R1 = R1 - R2
            {JNZ, 0, 1, 0, 2},   // if R1 != 0, jump to address 2
            {HALT, 0, 0, 0, 0}
        }
    };

    // Example timing instruction usage:
    //   {LDI, 3, 0, 0, 5},       // R3 = 5
    //   {DELAY, 0, 3, 0, 0},     // DELAY R3
    //   {WAIT_PIN, 0, 3, 0, 0},  // WAIT_PIN timeout from R3
    //
    // WAIT_PIN assumes the pin does not satisfy the condition before timeout
    // when calculating WCET.

    const WCETResult result = analyze_program(program);
    print_report(result);

    return result.status == AnalysisStatus::FINITE ? 0 : 1;
}
