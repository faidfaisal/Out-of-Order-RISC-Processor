module cache #(
    SET_ASSOCIATIVITY = 2, 
    CACHE_SIZE = 32_768,
    BLOCK_SIZE = 64)(
        input clk,
        input rst_n,
        input [31:0] addr,
        input [BLOCK_SIZE*8-1:0] write_data,
        input write_enable,
        output logic [BLOCK_SIZE*8-1:0] read_data,
        output logic hit
    );

    localparam OFFSET_BITS = $clog2(BLOCK_SIZE);
    localparam IDX_BITS = $clog2(CACHE_SIZE / (BLOCK_SIZE * SET_ASSOCIATIVITY));
    localparam TAG_BITS = 32 - OFFSET_BITS - IDX_BITS;
    localparam NUM_BLOCKS = CACHE_SIZE / (BLOCK_SIZE * SET_ASSOCIATIVITY);

    logic [TAG_BITS-1:0] tag_array [NUM_BLOCKS-1:0][SET_ASSOCIATIVITY-1:0];
    logic [BLOCK_SIZE*8-1:0] data_array [NUM_BLOCKS-1:0][SET_ASSOCIATIVITY-1:0];
    logic valid_array [NUM_BLOCKS-1:0][SET_ASSOCIATIVITY-1:0];
    logic dirty_array [NUM_BLOCKS-1:0][SET_ASSOCIATIVITY-1:0];
    logic lru_array [NUM_BLOCKS-1:0]; // 2-way LRU for each set (0 = way 0 is LRU, 1 = way 1 is LRU)

    logic [OFFSET_BITS-1:0] offset;
    logic [IDX_BITS-1:0] index;
    logic [TAG_BITS-1:0] tag;

    logic lru_way;

    assign offset = addr[OFFSET_BITS - 1 : 0];
    assign index = addr[OFFSET_BITS + IDX_BITS - 1 : OFFSET_BITS];
    assign tag = addr[31 -: TAG_BITS];

    assign lru_way = lru_array[index];

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            // Reset logic for valid and dirty bits
            for (int i = 0; i < SET_ASSOCIATIVITY; i++) begin
                for (int j = 0; j < NUM_BLOCKS; j++) begin
                    valid_array[i][j] <= 1'b0;
                    dirty_array[i][j] <= 1'b0;
                end
            end
        end else begin
            // Cache access logic (read/write)

            // Read logic
            hit <= 1'b0;
            read_data <= '0;

            for (int j = 0; j < SET_ASSOCIATIVITY; j++) begin
                if (valid_array[index][j] && tag_array[index][j] == tag) begin
                    hit <= 1'b1;
                    read_data <= data_array[index][j];
                    break;
                end
            end
            if (write_enable) begin
                // Write logic 
                // Find the LRU block to replace
                tag_array[index][lru_way] <= tag;
                data_array[index][lru_way] <= write_data;
                valid_array[index][lru_way] <= 1'b1;
                dirty_array[index][lru_way] <= 1'b1;
                lru_array[index] <= ~lru_way; // Update LRU
                    
            end
        end
    end    
    
endmodule
