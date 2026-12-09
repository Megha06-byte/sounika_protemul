
#include <bits/stdc++.h>
using namespace std;

const long long INF = LLONG_MAX / 4;

struct Task {
    int id;
    long long T;  // Execution time
    long long D;  // Absolute deadline
};

struct ScheduleResult {
    bool feasible;
    vector<int> order;
    long long total_time;
};

// --------------------------------------------------
// SUBSET DP SCHEDULER
// --------------------------------------------------

ScheduleResult scheduleTasks(const vector<Task>& tasks) {

    int N = tasks.size();

    if (N >= 31)
        throw invalid_argument("Too many tasks for int bitmask");

    int STATES = 1 << N;

    vector<long long> dp(STATES, INF);
    vector<int> parent(STATES, -1);
    vector<int> last_task(STATES, -1);

    // Base state: no tasks scheduled
    dp[0] = 0;

    // Explore all reachable subsets
    for (int mask = 0; mask < STATES; mask++) {

        if (dp[mask] == INF)
            continue;

        // Try appending every unscheduled task
        for (int i = 0; i < N; i++) {

            // Skip if task i is already scheduled
            if (mask & (1 << i))
                continue;

            int newmask = mask | (1 << i);

            // Completion time after executing task i
            long long new_time = dp[mask] + tasks[i].T;

            // Check task i's deadline
            if (new_time <= tasks[i].D) {

                if (new_time < dp[newmask]) {

                    dp[newmask] = new_time;

                    // Store reconstruction information
                    parent[newmask] = mask;
                    last_task[newmask] = i;
                }
            }
        }
    }

    int fullmask = STATES - 1;

    // No valid ordering found
    if (dp[fullmask] == INF)
        return {false, {}, -1};

    // Reconstruct schedule backwards
    vector<int> order;
    int mask = fullmask;

    while (mask != 0) {

        int task_index = last_task[mask];

        if (task_index == -1)
            throw runtime_error("Invalid parent information");

        order.push_back(tasks[task_index].id);

        mask = parent[mask];
    }

    reverse(order.begin(), order.end());

    return {true, order, dp[fullmask]};
}

// --------------------------------------------------
// INDEPENDENT SCHEDULE VALIDATOR
// --------------------------------------------------

bool validateSchedule(
    const vector<Task>& tasks,
    const ScheduleResult& result
) {

    if (!result.feasible)
        return false;

    if (result.order.size() != tasks.size())
        return false;

    long long current_time = 0;
    set<int> executed;

    for (int id : result.order) {

        // Find corresponding task
        auto it = find_if(
            tasks.begin(), tasks.end(),
            [&](const Task& t) { return t.id == id; }
        );

        if (it == tasks.end())
            return false;

        // Detect duplicate execution
        if (!executed.insert(id).second)
            return false;

        current_time += it->T;

        // Check deadline
        if (current_time > it->D)
            return false;
    }

    return executed.size() == tasks.size()
        && current_time == result.total_time;
}

// --------------------------------------------------
// TEST RUNNER
// --------------------------------------------------

void runTest(
    const string& test_name,
    const vector<Task>& tasks,
    bool expected_feasibility
) {

    cout << "\n====================================\n";
    cout << "TEST: " << test_name << "\n";
    cout << "====================================\n";

    cout << "Input tasks:\n";

    for (const auto& t : tasks) {
        cout << "Task " << t.id
             << " | T = " << t.T
             << " | D = " << t.D << "\n";
    }

    ScheduleResult result = scheduleTasks(tasks);

    cout << "\nScheduler result: ";

    if (result.feasible) {

        cout << "FEASIBLE\n";

        cout << "Execution order: ";

        for (int id : result.order)
            cout << "J" << id << " ";

        cout << "\nTotal execution time: "
             << result.total_time << "\n";

    } else {

        cout << "INFEASIBLE\n";
    }

    bool correctness =
        (result.feasible == expected_feasibility);

    bool schedule_valid =
        result.feasible && validateSchedule(tasks, result);

    bool passed = correctness &&
        (!result.feasible || schedule_valid);

    cout << "Expected feasibility: "
         << (expected_feasibility ? "FEASIBLE" : "INFEASIBLE")
         << "\n";

    cout << "Independent validation: "
         << (!result.feasible ? "N/A" :
             (schedule_valid ? "PASS" : "FAIL"))
         << "\n";

    cout << "TEST STATUS: "
         << (passed ? "PASS" : "FAIL") << "\n";
}

// --------------------------------------------------
// MAIN: TEST CASES
// --------------------------------------------------

int main() {

    // Test 1: Feasible four-task batch
    vector<Task> test1 = {
        {1, 5, 20},
        {2, 8, 25},
        {3, 4, 12},
        {4, 6, 30}
    };

    runTest("Feasible batch", test1, true);


    // Test 2: Impossible even when scheduled optimally
    vector<Task> test2 = {
        {1, 4, 4},
        {2, 3, 6}
    };

    runTest("Infeasible batch", test2, false);


    // Test 3: Completion exactly at deadline
    vector<Task> test3 = {
        {1, 5, 5},
        {2, 3, 8}
    };

    runTest("Exact deadline boundary", test3, true);


    // Test 4: Single task
    vector<Task> test4 = {
        {1, 10, 10}
    };

    runTest("Single task", test4, true);


    // Test 5: Single task misses deadline
    vector<Task> test5 = {
        {1, 10, 9}
    };

    runTest("Single task deadline violation", test5, false);


    // Test 6: All tasks have identical deadlines
    vector<Task> test6 = {
        {1, 2, 10},
        {2, 3, 10},
        {3, 4, 10},
        {4, 1, 10}
    };

    runTest("Identical deadlines", test6, true);

    cout << "\n====================================\n";
    cout << "ALL TESTS COMPLETED\n";
    cout << "====================================\n";

    return 0;
}
