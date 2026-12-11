
module waveform_arbiter #(
    parameter integer FIFO_DEPTH        = 16,
    parameter integer FIFO_PTR_WIDTH    =
        (FIFO_DEPTH <= 2) ? 1 : $clog2(FIFO_DEPTH),
    parameter integer FIFO_COUNT_WIDTH  = $clog2(FIFO_DEPTH + 1)
) (
    input wire clk,
    input wire reset,

    // =================================================
    // MAIN PROCESSOR: BUFFER ALLOCATION
    // =================================================

    input wire main_wave_gen_req,
    output wire main_wave_gen_ready,
    output wire main_wave_gen_accept,
    output wire main_wave_gen_buffer_id,

    // MAIN PROCESSOR: FIFO WRITE
    input wire main_wave_wr_valid,
    output wire main_wave_wr_ready,
    input wire [31:0] main_wave_wr_data,

    // MAIN PROCESSOR: COMMIT
    input wire main_wave_commit,
    output wire main_wave_commit_ready,

    // =================================================
    // HELPER PROCESSOR: BUFFER ALLOCATION
    // =================================================

    input wire helper_wave_gen_req,
    output wire helper_wave_gen_ready,
    output wire helper_wave_gen_accept,
    output wire helper_wave_gen_buffer_id,

    // HELPER PROCESSOR: FIFO WRITE
    input wire helper_wave_wr_valid,
    output wire helper_wave_wr_ready,
    input wire [31:0] helper_wave_wr_data,

    // HELPER PROCESSOR: COMMIT
    input wire helper_wave_commit,
    output wire helper_wave_commit_ready,

    // =================================================
    // SHARED PLAYBACK STATUS
    // =================================================

    output wire wave_busy,
    output wire wave_done,
    output wire [FIFO_COUNT_WIDTH-1:0] wave_level,

    // =================================================
    // SHARED GPIO WAVEFORM OUTPUT
    // =================================================

    output wire wave_gpio_write,
    output wire [7:0] wave_gpio_mask,
    output wire [7:0] wave_gpio_value,
    output wire wave_gpio_owned
);

    // =================================================
    // OWNER ENCODING
    // =================================================

    localparam OWNER_NONE   = 2'b00;
    localparam OWNER_MAIN   = 2'b01;
    localparam OWNER_HELPER = 2'b10;

    reg [1:0] owner;
    reg owner_valid;

    reg owner_buffer_id;

    // =================================================
    // SUBSYSTEM INTERFACE
    // =================================================

    reg subsystem_gen_req;
    wire subsystem_gen_grant;
    wire subsystem_gen_buffer_id;

    reg subsystem_wr_valid;
    wire subsystem_wr_ready;
    reg [31:0] subsystem_wr_data;

    reg subsystem_commit;
    wire subsystem_commit_ready;

    // =================================================
    // BUFFER ALLOCATION ARBITRATION
    // Main processor has priority.
    // =================================================

    always @(*) begin

        subsystem_gen_req = 1'b0;

        if (!owner_valid) begin

            if (main_wave_gen_req)
                subsystem_gen_req = 1'b1;

            else if (helper_wave_gen_req)
                subsystem_gen_req = 1'b1;

        end

    end

    // The subsystem's grant is already request-qualified.
    // Therefore, it represents the actual allocation acceptance.

    assign main_wave_gen_ready =
        !owner_valid &&
        main_wave_gen_req &&
        subsystem_gen_grant;

    assign helper_wave_gen_ready =
        !owner_valid &&
        !main_wave_gen_req &&
        helper_wave_gen_req &&
        subsystem_gen_grant;

    assign main_wave_gen_accept =
        main_wave_gen_req && main_wave_gen_ready;

    assign helper_wave_gen_accept =
        helper_wave_gen_req && helper_wave_gen_ready;

    // Buffer ID is meaningful on the allocation handshake.
    assign main_wave_gen_buffer_id =
        (owner_valid && owner == OWNER_MAIN) ?
            owner_buffer_id : subsystem_gen_buffer_id;

    assign helper_wave_gen_buffer_id =
        (owner_valid && owner == OWNER_HELPER) ?
            owner_buffer_id : subsystem_gen_buffer_id;

    // =================================================
    // PRODUCER WRITE ROUTING
    // =================================================

    always @(*) begin

        subsystem_wr_valid = 1'b0;
        subsystem_wr_data = 32'b0;

        if (owner_valid && owner == OWNER_MAIN) begin

            subsystem_wr_valid = main_wave_wr_valid;
            subsystem_wr_data = main_wave_wr_data;

        end

        else if (owner_valid && owner == OWNER_HELPER) begin

            subsystem_wr_valid = helper_wave_wr_valid;
            subsystem_wr_data = helper_wave_wr_data;

        end

    end

    assign main_wave_wr_ready =
        owner_valid &&
        (owner == OWNER_MAIN) &&
        subsystem_wr_ready;

    assign helper_wave_wr_ready =
        owner_valid &&
        (owner == OWNER_HELPER) &&
        subsystem_wr_ready;

    // =================================================
    // COMMIT ROUTING
    // =================================================

    always @(*) begin

        subsystem_commit = 1'b0;

        if (owner_valid && owner == OWNER_MAIN)
            subsystem_commit = main_wave_commit;

        else if (owner_valid && owner == OWNER_HELPER)
            subsystem_commit = helper_wave_commit;

    end

    assign main_wave_commit_ready =
        owner_valid &&
        (owner == OWNER_MAIN) &&
        subsystem_commit_ready;

    assign helper_wave_commit_ready =
        owner_valid &&
        (owner == OWNER_HELPER) &&
        subsystem_commit_ready;

    wire commit_fire =
        subsystem_commit && subsystem_commit_ready;

    // =================================================
    // OWNERSHIP MANAGEMENT
    // =================================================

    always @(posedge clk) begin

        if (reset) begin

            owner <= OWNER_NONE;
            owner_valid <= 1'b0;
            owner_buffer_id <= 1'b0;

        end

        else begin

            // Acquire ownership when the subsystem grants
            // the requested generation buffer.

            if (main_wave_gen_accept) begin

                owner <= OWNER_MAIN;
                owner_valid <= 1'b1;
                owner_buffer_id <= subsystem_gen_buffer_id;

            end

            else if (helper_wave_gen_accept) begin

                owner <= OWNER_HELPER;
                owner_valid <= 1'b1;
                owner_buffer_id <= subsystem_gen_buffer_id;

            end

            // Release ownership only after the subsystem
            // accepts the commit request.

            else if (commit_fire) begin

                owner <= OWNER_NONE;
                owner_valid <= 1'b0;

            end

        end

    end

    // =================================================
    // WAVEFORM SUBSYSTEM
    // =================================================

    waveform_subsystem #(
        .FIFO_DEPTH(FIFO_DEPTH),
        .FIFO_PTR_WIDTH(FIFO_PTR_WIDTH),
        .FIFO_COUNT_WIDTH(FIFO_COUNT_WIDTH)
    ) u_waveform_subsystem (

        .clk(clk),
        .reset(reset),

        // Generation allocation
        .wave_gen_req(subsystem_gen_req),
        .wave_gen_grant(subsystem_gen_grant),
        .wave_gen_buffer_id(subsystem_gen_buffer_id),

        // Producer write interface
        .wave_wr_valid(subsystem_wr_valid),
        .wave_wr_ready(subsystem_wr_ready),
        .wave_wr_data(subsystem_wr_data),

        // Commit interface
        .wave_commit(subsystem_commit),
        .wave_commit_ready(subsystem_commit_ready),

        // Playback status
        .wave_busy(wave_busy),
        .wave_done(wave_done),
        .wave_level(wave_level),

        // GPIO waveform output
        .wave_gpio_write(wave_gpio_write),
        .wave_gpio_mask(wave_gpio_mask),
        .wave_gpio_value(wave_gpio_value),
        .wave_gpio_owned(wave_gpio_owned)
    );

endmodule
