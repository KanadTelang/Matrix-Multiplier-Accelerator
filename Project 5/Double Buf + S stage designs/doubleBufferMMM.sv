// THIS DESIGN USES A THREE STAGE PIPELINED MULT DESIGN FOR THE MAC. 
module MMM #(
        parameter INW = 12,
        parameter OUTW = 32,
        parameter M = 7,
        parameter N = 9,
        parameter MAXK = 8,
        localparam K_BITS = $clog2(MAXK+1),
        localparam A_ADDR_BITS = $clog2(M*MAXK), // local parameters for getting the sizes of A and B read addresses. 
        localparam B_ADDR_BITS = $clog2(MAXK*N)
    )(
        input clk,
        input reset,
        input [INW-1:0] INPUT_TDATA,
        input INPUT_TVALID,
        input [K_BITS:0] INPUT_TUSER,
        output logic INPUT_TREADY,
        output [OUTW-1:0] OUTPUT_TDATA,
        output OUTPUT_TVALID,
        input OUTPUT_TREADY
    );
    logic [$clog2(M)-1:0] m;  // for status report. Did not have the size of m and n as counters that caused an issue becoz of which I always stayed in the compute
    logic [$clog2(N)-1:0] n; 
    logic [K_BITS-1:0] k; // these are the iterators/ counters that help us to calculate A and B read address

    logic loaded1; // signal that tells if the matrices were loaded. Internal signal to the MMM unit. 
    logic loaded2; // different loaded signals for both the memories. In order to keep track of whihc mem is being loaded. 
    logic newA1; 
    logic newA2; // signals to see if we are going to preserve the A matrix in any case. If we are then don't load in the other mem and just keep using the current one. If not, load in the second mem. 
    logic comfin; // compute finished internal signal for the MMM unit. 
    logic comfin1; 
    logic comfin2; // compute finish signals that would route the actual comfin signal to either memories depending on which memoriy is being computed on rn. 
    logic TVAL1; 
    logic TVAL2; // This essentially is a signal that determines if I even want to write data to either of the memories. This will be anded with the TVALID and the values of these signals would be controlled by the control unit(FSM)
    logic [K_BITS-1:0] K1; // Number of cols in the first matrix of the number of rows in the second matrix. 
    logic [K_BITS-1:0] K2; // Number of cols in the first matrix of the number of rows in the second matrix. 
    logic [A_ADDR_BITS-1:0] A1_addr; 
    logic [B_ADDR_BITS-1:0] B1_addr; // read address inputs to the memories that are connected to the address ports
    logic [A_ADDR_BITS-1:0] A2_addr; 
    logic [B_ADDR_BITS-1:0] B2_addr; // read address inputs to the memories that are connected to the address ports
    logic [INW-1:0] A1_data; 
    logic [INW-1:0] B1_data; // data that goes from the mem to the mac unit. 
    logic [INW-1:0] A2_data; 
    logic [INW-1:0] B2_data; // data that goes from the mem to the mac unit. 
    logic [INW-1:0] A_data; // These signals are for the mac unit. Depending on what mem is providing the input, A adn B data would get their values. A1,A2 would be muxed. 
    logic [INW-1:0] B_data; 
    logic valid_input; 
    logic clear_acc; // internal signals that connect to the MAC unit. 
    logic [OUTW-1:0] mac_out; 
    logic fifo_wr_en; 
    logic [$clog2(N+1)-1:0] cap; // capacity of the fifo of size N
    logic wr1; 
    logic wr2; 
    logic wr3; 
    logic underCompute1; 
    logic underCompute2; // indicating which memory's elements are being computed upon. 
    logic tready1; 
    logic tready2;

    input_mems #(INW,M, N, MAXK) matrixMems1(.clk(clk), .reset(reset), .AXIS_TDATA(INPUT_TDATA), .AXIS_TVALID(INPUT_TVALID && TVAL1), .AXIS_TUSER(INPUT_TUSER), .AXIS_TREADY(tready1), .matrices_loaded(loaded1), .compute_finished(comfin1), .K(K1), .A_read_addr(A1_addr), .B_read_addr(B1_addr), .A_data(A1_data), .B_data(B1_data));
    input_mems #(INW,M, N, MAXK) matrixMems2(.clk(clk), .reset(reset), .AXIS_TDATA(INPUT_TDATA), .AXIS_TVALID(INPUT_TVALID && TVAL2), .AXIS_TUSER(INPUT_TUSER), .AXIS_TREADY(tready2), .matrices_loaded(loaded2), .compute_finished(comfin2), .K(K2), .A_read_addr(A2_addr), .B_read_addr(B2_addr), .A_data(A2_data), .B_data(B2_data)); 
    mac_pipe #(INW, OUTW) mac(.clk(clk), .reset(reset), .clear_acc(clear_acc), .valid_input(valid_input), .out(mac_out), .in0(A_data), .in1(B_data)); 
    fifo_out #(OUTW, N) fifo(.clk(clk), .reset(reset), .data_in(mac_out), .wr_en(fifo_wr_en), .capacity(cap), .AXIS_TDATA(OUTPUT_TDATA), .AXIS_TVALID(OUTPUT_TVALID), .AXIS_TREADY(OUTPUT_TREADY));// The depth of our fifo is going to be N therefore the Depth parameter in our case is the size of a row. 
    
    enum{start, mem, compute, outfifo} present, next; // three states being used for the FSM representing the composite elements of the multiplier
     //One thing we need to take care of is that if the second mem is done loading and the first one is not done computing. 
    //next state logic 

    
    always_comb begin 
        INPUT_TREADY = tready1 || tready2; 
        newA1 = INPUT_TUSER[0]; 
        newA2 = INPUT_TUSER[0]; 
        comfin = 0; 
        wr1 = 0; 
        // A_addr = m * K + k; 
        // B_addr = N * k + n;  IF I DO HAVE LATCH ISSUES I CAN RESOLVE THEM LATERRRRRRRR
        next = mem; // this is when a reset hasn't been asserted yet so we're not in any state. 

        if (present == start) begin 
            next = mem; 
            TVAL1 = 1; // as we are going to load the memories for the first time, we can start loading in the first one. 
            TVAL2 = 0; 
            underCompute1 = 0; 
            underCompute2 = 0; // because at this stage non of the memory element would be computed on. 
        end 

        if (present == mem) begin 
            wr1= 0;
            comfin = 0; 
            comfin1 = 0; 
            comfin2 = 0; // comfin signals need to be set back down to a zero. we need to make sure that we don't transition states with perfomring the operations that we need to perform here.  
            //valid_input = 0; 
            // m=0; 
            // n=0; 
            // k=0; 
            // MAYBE THE NEWA SHOULD NOT BE INSIDE OF LOADED????? 
            //clear_acc = 1; // clear the accumulator in the mac when we are loading memories so that we it can be used for the new computations once the new memories are loaded. 
            if (loaded1 == 1 && underCompute2 ==0) begin // the first mem is loaded  //MAYBE INSTEAD OF BASING IT ON COMFIN OF THE OTHER ONE BASE IT ON UNDERCOMPUTE. 
                next = compute; // only when mem 2 is not under compute can this one move to the compute stage. 
                underCompute1 = 1;
                // if(underCompute2 == 0) begin 
                //     underCompute1 = 1; // cuz this will be under compute 
                // end
                // I can only be in the compute state again given that the prev computation is finished 
                //TVAL1 = 0; // DOn't really need this cuz when loaded1 is asserted part3 would make sure that tready is low and we don't have to worry about taking in values in mem1.
                if (newA1 == 1) begin // we know that we are going to get a new A then start loading into the second memory
                    TVAL2 = 1; // we don't have to set TVAL1 to zero cuz as loaded1 was asserted part 3would take care of TREADY. 
                    TVAL1 = 0;
                end
                else begin 
                    TVAL2 = 0; // if we know that there isn't going to be a newA then don't load in the other memory. 
                    TVAL1 = 1; //tready is 0
                end // HAVE NOT INITIALIZED NEWA1 adn NEWA2 yet. JUST DO THAT AS AN ASSERT STATEMENT OUTSIDE. 
            end 
            else if(loaded2 == 1 && underCompute1 == 0) begin // ADD A CONDITION SAYING THAT YOU CAN ONLY MOVE TO THE NEXT STATE KNOWING THAT THE OTHER STATES COMFIN IS 1??? 
                next = compute; 
                underCompute2 = 1; // declare that as you're now moving to the compute stage. 
                // if(underCompute1 == 0) begin 
                //     underCompute2 = 1; // this kinda ensures the exclusivity that the memories share during computation. 
                // end
                 //TVAL2 = 0;// HOW DO I SEND THIS BACK TO LOAD MATRIX B IF NEWA2 IS A ZERO!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!***********************************************
                if(newA2 == 1) begin // once mem2 is loaded and the value of newA is 1 cuz newA = newA1 = newA2 we can say that start loading this into mem1. 
                    TVAL1 = 1; // as we know that we are not reusing the old A matrix. 
                    TVAL2 = 0;
                end
                else begin 
                    TVAL1 = 0; 
                    TVAL2 = 1; // if newA was zero then we are to load in the same mem.  
                end 
            end 
            else begin 
                next = mem; // stay in this state until the memories are loaded. 
            end 
        end

        if (present == compute) begin 
            wr1 = 0;
            //clear_acc = 0; // set the clear accumulate to zero 
            if (loaded1 == 1 && underCompute2 ==0) begin // the first mem is loaded  //MAYBE INSTEAD OF BASING IT ON COMFIN OF THE OTHER ONE BASE IT ON UNDERCOMPUTE. 
                //next = compute; // only when mem 2 is not under compute can this one move to the compute stage. 
                underCompute1 = 1;
                // if(underCompute2 == 0) begin 
                //     underCompute1 = 1; // cuz this will be under compute 
                // end
                // I can only be in the compute state again given that the prev computation is finished 
                //TVAL1 = 0; // DOn't really need this cuz when loaded1 is asserted part3 would make sure that tready is low and we don't have to worry about taking in values in mem1.
                if (newA1 == 1) begin // we know that we are going to get a new A then start loading into the second memory
                    TVAL2 = 1; // we don't have to set TVAL1 to zero cuz as loaded1 was asserted part 3would take care of TREADY. 
                    TVAL1 = 0;
                end
                else begin 
                    TVAL2 = 0; // if we know that there isn't going to be a newA then don't load in the other memory. 
                    TVAL1 = 1; //tready is 0
                end // HAVE NOT INITIALIZED NEWA1 adn NEWA2 yet. JUST DO THAT AS AN ASSERT STATEMENT OUTSIDE. 
            end 
            else if(loaded2 == 1 && underCompute1 == 0) begin // ADD A CONDITION SAYING THAT YOU CAN ONLY MOVE TO THE NEXT STATE KNOWING THAT THE OTHER STATES COMFIN IS 1??? 
                //next = compute; 
                underCompute2 = 1; // declare that as you're now moving to the compute stage. 
                // if(underCompute1 == 0) begin 
                //     underCompute2 = 1; // this kinda ensures the exclusivity that the memories share during computation. 
                // end
                 //TVAL2 = 0;// HOW DO I SEND THIS BACK TO LOAD MATRIX B IF NEWA2 IS A ZERO!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!***********************************************
                if(newA2 == 1) begin // once mem2 is loaded and the value of newA is 1 cuz newA = newA1 = newA2 we can say that start loading this into mem1. 
                    TVAL1 = 1; // as we know that we are not reusing the old A matrix. 
                    TVAL2 = 0;
                end
                else begin 
                    TVAL1 = 0; 
                    TVAL2 = 1; // if newA was zero then we are to load in the same mem.  
                end 
            end // THIS BLOCK MAKES SURE THAT WE MAKE TRANSITIONS TO THE VALUE OF TVAL1 AND TVAL2 EVEN WHEN WE ARE NO IN THE MEM STAGE IF WE CAN STILL LOAD INTO MATRICES. 

            if (underCompute1 == 1) begin 
                A1_addr = m * K1 + k; 
                B1_addr = N * k + n; 
                A_data = A1_data; 
                B_data = B1_data;
                if (k == K1) begin // becuase we are computing for mem1
                    //valid_input = 0;
                    next = outfifo; 
                end 
                else begin 
                    //valid_input = 1; 
                    next = compute; // stay in compute as long as you haven't parsed one full row for A/ col for B.  
                end  
            end
            if (underCompute2 == 1) begin 
                A2_addr = m * K2 + k; // if the second mem is under compute, send the corrsponding addresses to the second mem. 
                B2_addr = N * k + n; 
                A_data = A2_data; 
                B_data = B2_data;
                if (k == K2) begin // becuase we are computing for mem1
                    //valid_input = 0;
                    next = outfifo; 
                end 
                else begin 
                    //valid_input = 1; 
                    next = compute; // stay in compute as long as you haven't parsed one full row for A/ col for B.  
                end  
            end

            // A_addr = m * K + k; 
            // B_addr = N * k + n; 
            // //valid_input = 0; // cuz you wanna keep computing in this state. 
            // if (k == K) begin 
            //     //valid_input = 0;
            //     next = outfifo; 
            // end 
            // else begin 
            //     //valid_input = 1; 
            //     next = compute; // stay in compute as long as you haven't parsed one full row for A/ col for B.  
            // end  
        end  

        if (present == outfifo) begin 
            //valid_input = 0; 
            //
            if (loaded1 == 1 && underCompute2 ==0) begin // the first mem is loaded  //MAYBE INSTEAD OF BASING IT ON COMFIN OF THE OTHER ONE BASE IT ON UNDERCOMPUTE. 
                //next = compute; // only when mem 2 is not under compute can this one move to the compute stage. 
                underCompute1 = 1;
                // if(underCompute2 == 0) begin 
                //     underCompute1 = 1; // cuz this will be under compute 
                // end
                // I can only be in the compute state again given that the prev computation is finished 
                //TVAL1 = 0; // DOn't really need this cuz when loaded1 is asserted part3 would make sure that tready is low and we don't have to worry about taking in values in mem1.
                if (newA1 == 1) begin // we know that we are going to get a new A then start loading into the second memory
                    TVAL2 = 1; // we don't have to set TVAL1 to zero cuz as loaded1 was asserted part 3would take care of TREADY. 
                    TVAL1 = 0;
                end
                else begin 
                    TVAL2 = 0; // if we know that there isn't going to be a newA then don't load in the other memory. 
                    TVAL1 = 1; //tready is 0
                end // HAVE NOT INITIALIZED NEWA1 adn NEWA2 yet. JUST DO THAT AS AN ASSERT STATEMENT OUTSIDE. 
            end 
            else if(loaded2 == 1 && underCompute1 == 0) begin // ADD A CONDITION SAYING THAT YOU CAN ONLY MOVE TO THE NEXT STATE KNOWING THAT THE OTHER STATES COMFIN IS 1??? 
                //next = compute; 
                underCompute2 = 1; // declare that as you're now moving to the compute stage. 
                // if(underCompute1 == 0) begin 
                //     underCompute2 = 1; // this kinda ensures the exclusivity that the memories share during computation. 
                // end
                 //TVAL2 = 0;// HOW DO I SEND THIS BACK TO LOAD MATRIX B IF NEWA2 IS A ZERO!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!***********************************************
                if(newA2 == 1) begin // once mem2 is loaded and the value of newA is 1 cuz newA = newA1 = newA2 we can say that start loading this into mem1. 
                    TVAL1 = 1; // as we know that we are not reusing the old A matrix. 
                    TVAL2 = 0;
                end
                else begin 
                    TVAL1 = 0; 
                    TVAL2 = 1; // if newA was zero then we are to load in the same mem.  
                end 
            end // iF A FAVORABLE CONDITION TO LOAD INTO A MEM IS OBSERVED IN ANY STAGE, AND IT IS POSSIBLE TO LOAD. JUST LOAD!!! 


            if (cap > 0) begin // if there are elements in the fifo then enable the write enable and go to the next state. 
                wr1 = 1; 
                if (m == M-1 && n == N-1) begin // all rows and cols have been computed. 
                    next = mem; 
                    //clear_acc = 1; // clear the accumulate reg for new computations after writing to the fifo. 
                    if (underCompute1 == 1) begin 
                        comfin = 1; 
                        comfin1 = comfin; 
                        comfin2 = ~comfin1; 
                        underCompute1 = 0; // here as we are going back to the mem, and we have asserted compute finish, we can set the undercompute signal to 0; 
                    end
                    if (underCompute2 == 1) begin 
                        comfin = 1; 
                        comfin2 = comfin; 
                        comfin1 = ~comfin2; 
                        underCompute2 = 0; // here as we are going back to the mem, and we have asserted compute finish, we can set the undercompute signal to 0; 
                    end

                    //comfin = 1; 
                end
                else begin 
                    next = compute; 
                    //clear_acc = 1;
                end 
            end
            else begin 
                next = outfifo; 
            end 
        end
    end 

    //valid input logic 
    always_ff @(posedge clk) begin 
        if (present == compute) begin 
            if (underCompute1 == 1 && k < K1) begin 
                valid_input <= 1; 
            end
            else if(underCompute2 ==1 && k < K2) begin 
                valid_input <= 1; 
            end 
            else begin 
                valid_input <= 0; 
            end 
        end
        else begin 
            valid_input <= 0; 
        end
        // if (present == compute && k < K) begin 
        //     valid_input <= 1; 
        // end 
        // else begin 
        //     valid_input <= 0; 
        // end 
    end 

    // fifo _ wr _ en logic 
    always_ff @(posedge clk) begin 
        wr2 <= wr1; 
        wr3 <= wr2; 
        fifo_wr_en <= wr3;
        clear_acc <= wr3; 
        //if(present == outfifo)
    end


    // k logic // the innermost iterator for the for loop in the pseudocode. 
    always_ff @(posedge clk) begin 
        if (present != next) begin  //****** MAY NEED THIS. 
            k <= 0; 
        end 
        else if(present == compute && underCompute1 == 1 && k < K1) begin 
            k <= k + 1; // increment the counter in every cycle
        end
        else if(present == compute && underCompute2 == 1 && k < K2) begin 
            k <= k + 1; // increment the counter in every cycle
        end 
        if(present == mem) begin 
            k <= 0; 
        end 
    end 

    // m and n logic. m represents the number of rows and n reps the number of cols. 
    always_ff @(posedge clk) begin 
        if(present == outfifo && next == compute) begin  // only change the values of these when you're going to compute state so you know that the value already has been written 
            n <= n + 1; 
            if (n == N-1) begin 
                m <= m + 1; 
                n <= 0; 
            end
        end
        if (present == mem) begin 
            m <= 0; 
            n <= 0; 
        end 
    end 

    // state registers 
    always_ff @(posedge clk) begin 
        if (reset == 1) begin 
            present <= start; // whenever reset is asserted go to the first state and load memories.
            // m <= 0; 
            // n <= 0; 
            // k <= 0; 
        end 
        else begin 
            present <= next; 
        end 
    end 


endmodule