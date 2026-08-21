module rat #(
    parameter NUM_ARCH_REGS = 32,
    parameter NUM_PHYS_REGS = 128
)(
    input logic clk,
    input logic rst_n,

    // Source architectural registers
    input logic [$clog2(NUM_ARCH_REGS)-1:0] src1_arch,
    input logic [$clog2(NUM_ARCH_REGS)-1:0] src2_arch,

    // Source physical registers
    output logic [$clog2(NUM_PHYS_REGS)-1:0] src1_phys,
    output logic [$clog2(NUM_PHYS_REGS)-1:0] src2_phys,

    // Destination rename
    input logic rename_valid,
    input logic [$clog2(NUM_ARCH_REGS)-1:0] dest_arch,
    input logic [$clog2(NUM_PHYS_REGS)-1:0] dest_phys
);

    // Number of bits needed for register numbers
    localparam ARCH_REG_BITS = $clog2(NUM_ARCH_REGS);
    localparam PHYS_REG_BITS = $clog2(NUM_PHYS_REGS);

    // RAT table
    // Index = architectural register
    // Value = physical register
    logic [PHYS_REG_BITS-1:0] rat_table [NUM_ARCH_REGS-1:0];

    // Read source register mappings
    assign src1_phys = rat_table[src1_arch];
    assign src2_phys = rat_table[src2_arch];

    always_ff @(posedge clk or negedge rst_n) begin

        // Reset
        if (!rst_n) begin

            // Initial mapping:
            // R0  -> P0
            // R1  -> P1
            // R2  -> P2
    
            for (int i = 0; i < NUM_ARCH_REGS; i++) begin
                rat_table[i] <= i;
            end

        end

        else begin

            // Rename destination register
            if (rename_valid) begin
                rat_table[dest_arch] <= dest_phys;
            end

        end
    end

endmodule
