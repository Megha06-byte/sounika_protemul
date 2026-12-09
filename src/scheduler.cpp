
#include <bits/stdc++.h>
using namespace std;

const int INF = 1e9;

struct Node {
    int mask;
    int curr_exec_time;
    int parent_mask;
    int last_task;
};

// Number of tasks
int N = 4;

// Task execution times
int T[] = {5, 8, 4, 6};

// Task deadlines
int D[] = {20, 25, 12, 30};

vector<int> finalpath;

int main() {

    // Total number of possible subsets
    int STATES = 1 << N;

    // DP array: minimum completion time for each subset
    vector<int> dp(STATES, INF);

    // Parent information for reconstructing the schedule
    vector<int> parent(STATES, -1);
    vector<int> last_task(STATES, -1);

    // Initially, no tasks have been scheduled
    dp[0] = 0;

    // Iterate over every possible subset of scheduled tasks
    for (int mask = 0; mask < STATES; mask++) {

        // Ignore subsets that cannot be reached through a valid schedule
        if (dp[mask] == INF)
            continue;

        // Try appending each task to the current schedule
        for (int i = 0; i < N; i++) {

            // Skip tasks that have already been scheduled
            if (mask & (1 << i))
                continue;

            // Add task i to the current subset
            int newmask = mask | (1 << i);

            // Calculate completion time after executing task i
            int new_time = dp[mask] + T[i];

            // Check whether task i meets its deadline
            if (new_time <= D[i]) {

                // Update if this is a better state
                if (new_time < dp[newmask]) {

                    dp[newmask] = new_time;

                    // Store predecessor information
                    parent[newmask] = mask;
                    last_task[newmask] = i;
                }
            }
        }
    }

    // Check whether all tasks can be scheduled
    int fullmask = STATES - 1;

    if (dp[fullmask] != INF) {

        cout << "FEASIBLE SCHEDULE FOUND\n";

        // Reconstruct the schedule backwards
        int mask = fullmask;

        while (mask != 0) {

            finalpath.push_back(last_task[mask]);

            mask = parent[mask];
        }

        // Reverse to obtain actual execution order
        reverse(finalpath.begin(), finalpath.end());

        // Print the final schedule
        cout << "\nExecution order: ";

        for (int task : finalpath) {
            cout << "T" << task << " ";
        }

        cout << "\n\nExecution timeline:\n";

        int current_time = 0;

        for (int task : finalpath) {

            current_time += T[task];

            cout << "Task T" << task
                 << " | Completion time: " << current_time
                 << " | Deadline: " << D[task]
                 << " | " << (current_time <= D[task] ? "PASS" : "FAIL")
                 << "\n";
        }

        cout << "\nTotal execution time: " << dp[fullmask] << "\n";

    } else {

        cout << "NO FEASIBLE SCHEDULE EXISTS\n";
    }

    return 0;
}
