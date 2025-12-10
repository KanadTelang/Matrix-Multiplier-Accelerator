module mac #(
parameter INW = 16,
parameter OUTW = 48,
localparam MINVAL = (64'd1<<(OUTW-1)),
localparam MAXVAL = (64'd1<<(OUTW-1))-1
)(
input signed [INW-1:0] in0, in1,
output logic signed [OUTW-1:0] out,
input clk, reset, clear_acc, valid_input
);

logic signed [2*INW -1 : 0] mult; //output signal for the multiplication. 
logic signed [OUTW-1 :0] sum; //output signal for the adder. 
logic signed [OUTW-1 :0] feedback ; // this is the signal that reps the value that is fed back from the register to the adder. 

always_comb begin 
    mult = in0* in1; 
    sum = mult + feedback; 
    if (feedback[OUTW-1] == mult[2*INW-1] && feedback[OUTW-1] != sum[OUTW-1]) begin // checks for overflow and underflow. 
            if(feedback[OUTW-1] == 0) begin 
                sum = MAXVAL; 
            end
            else if (feedback[OUTW-1] == 1) begin 
                sum = MINVAL; 
            end
    end
end 

always_ff @(posedge clk) begin
    if (reset == 1) begin
        out <= 0; // register resets to 0 when reset is synchronously asserted. 
        feedback<=  0;
    end
    else begin
        if(clear_acc == 1) begin 
            out <= 0;
            feedback <= 0;
        end 
        else if(valid_input == 1) begin
            out <= sum; 
            feedback <= sum;
        end  
    end           
end


endmodule