`timescale 1ns / 1ps

module traffic_project #(
    parameter integer CLK_HZ = 1000,
    parameter LED_ACTIVE_LOW = 1'b0
)(
    input clk, rst,
    input btn_speed, btn_hour, btn_emergency,
    output S_GREEN, N_GREEN, W_GREEN, E_GREEN,
    output S_LEFT, N_LEFT, W_LEFT, E_LEFT,
    output S_YELLOW, N_YELLOW, W_YELLOW, E_YELLOW,
    output S_RED, N_RED, W_RED, E_RED,
    output S_W_GREEN, N_W_GREEN, W_W_GREEN, E_W_GREEN,
    output S_W_RED, N_W_RED, W_W_RED, E_W_RED,
    output LCD_E, LCD_RS, LCD_RW,
    output [7:0] LCD_DATA
);
    localparam integer MS_DIV = CLK_HZ / 1000;
    reg [31:0] ms_div_count;
    wire tick_ms = (ms_div_count == MS_DIV - 1);

    always @(posedge clk or negedge rst) begin
        if (!rst) ms_div_count <= 0;
        else if (tick_ms) ms_div_count <= 0;
        else ms_div_count <= ms_div_count + 1'b1;
    end

    wire speed_pulse, hour_pulse, emergency_pulse;
    traffic_button b0(clk, rst, tick_ms, btn_speed, speed_pulse);
    traffic_button b1(clk, rst, tick_ms, btn_hour, hour_pulse);
    traffic_button b2(clk, rst, tick_ms, btn_emergency, emergency_pulse);

    reg [1:0] speed_mode;
    reg [7:0] speed_value;

    always @(posedge clk or negedge rst) begin
        if (!rst) speed_mode <= 0;
        else if (speed_pulse) speed_mode <= speed_mode + 1'b1;
    end

    always @* begin
        case (speed_mode)
            0: speed_value = 1;
            1: speed_value = 10;
            2: speed_value = 100;
            default: speed_value = 200;
        endcase
    end

    reg [4:0] hour;
    reg [5:0] minute, second;
    reg [10:0] clock_acc;
    wire [11:0] clock_sum = {1'b0, clock_acc} + speed_value;
    wire second_tick = tick_ms && (clock_sum >= 1000);
    wire hour_carry = second_tick && (second == 59) && (minute == 59);
    wire [5:0] hour_sum = {1'b0, hour} + hour_pulse + hour_carry;
    wire night_now = (hour < 8) || (hour >= 23);

    always @(posedge clk or negedge rst) begin
        if (!rst) begin
            hour <= 8; minute <= 0; second <= 0; clock_acc <= 0;
        end else begin
            if (tick_ms) begin
                if (clock_sum >= 1000) clock_acc <= clock_sum - 1000;
                else clock_acc <= clock_sum;
            end
            if (second_tick) begin
                if (second == 59) begin
                    second <= 0;
                    if (minute == 59) minute <= 0;
                    else minute <= minute + 1'b1;
                end else second <= second + 1'b1;
            end
            if (hour_pulse || hour_carry) begin
                if (hour_sum >= 24) hour <= hour_sum - 24;
                else hour <= hour_sum;
            end
        end
    end

    localparam A=3'd0, B=3'd1, C=3'd2, D=3'd3,
               E=3'd4, F=3'd5, G=3'd6, H=3'd7;

    function [2:0] sequence_state;
        input night;
        input [2:0] index;
        begin
            if (!night) begin
                case (index)
                    0: sequence_state=A; 1: sequence_state=D;
                    2: sequence_state=F; 3: sequence_state=E;
                    4: sequence_state=G; default: sequence_state=E;
                endcase
            end else begin
                case (index)
                    0: sequence_state=B; 1: sequence_state=A;
                    2: sequence_state=C; 3: sequence_state=A;
                    4: sequence_state=E; default: sequence_state=H;
                endcase
            end
        end
    endfunction

    reg [2:0] state, seq_index;
    reg cycle_night, yellow;
    reg [13:0] normal_ms;
    wire [13:0] normal_limit = cycle_night ? 14'd9000 : 14'd4000;
    wire [2:0] next_index = (seq_index == 5) ? 3'd0 : seq_index + 1'b1;

    localparam NORMAL=2'd0, EM_WAIT=2'd1, EM_RUN=2'd2, EM_RETURN=2'd3;
    reg [1:0] emergency_mode;
    reg [13:0] emergency_ms;

    always @(posedge clk or negedge rst) begin
        if (!rst) begin
            state <= A; seq_index <= 0; cycle_night <= 0;
            yellow <= 0; normal_ms <= 0;
            emergency_mode <= NORMAL; emergency_ms <= 0;
        end else begin
            if ((emergency_mode == NORMAL) && emergency_pulse) begin
                emergency_mode <= EM_WAIT;
                emergency_ms <= 0;
            end else if (tick_ms) begin
                case (emergency_mode)
                    NORMAL: begin
                        if (!yellow) begin
                            if (normal_ms == normal_limit - 1'b1) begin
                                normal_ms <= 0;
                                yellow <= 1;
                            end else normal_ms <= normal_ms + 1'b1;
                        end else begin
                            if (normal_ms == 999) begin
                                normal_ms <= 0;
                                yellow <= 0;
                                cycle_night <= night_now;
                                if (cycle_night != night_now) begin
                                    seq_index <= 0;
                                    state <= sequence_state(night_now, 0);
                                end else begin
                                    seq_index <= next_index;
                                    state <= sequence_state(night_now, next_index);
                                end
                            end else normal_ms <= normal_ms + 1'b1;
                        end
                    end

                    EM_WAIT: begin
                        if (emergency_ms == 999) begin
                            emergency_ms <= 0;
                            emergency_mode <= EM_RUN;
                        end else emergency_ms <= emergency_ms + 1'b1;
                    end

                    EM_RUN: begin
                        if (emergency_ms == 14999) begin
                            emergency_ms <= 0;
                            emergency_mode <= EM_RETURN;
                        end else emergency_ms <= emergency_ms + 1'b1;
                    end

                    EM_RETURN: begin
                        if (emergency_ms == 999) begin
                            emergency_ms <= 0;
                            emergency_mode <= NORMAL;
                        end else emergency_ms <= emergency_ms + 1'b1;
                    end
                endcase
            end
        end
    end

    wire [2:0] display_state = ((emergency_mode == EM_RUN) ||
                               (emergency_mode == EM_RETURN)) ? A : state;

    wire show_yellow = (emergency_mode == EM_WAIT) ||
                       (emergency_mode == EM_RETURN) ||
                       ((emergency_mode == NORMAL) && yellow);

    reg [3:0] straight_mask, left_mask, walk_mask;

    always @* begin
        straight_mask=0; left_mask=0; walk_mask=0;
        case (display_state)
            A: begin straight_mask=4'b1100; walk_mask=4'b0011; end
            B: begin straight_mask=4'b1000; left_mask=4'b1000; walk_mask=4'b0001; end
            C: begin straight_mask=4'b0100; left_mask=4'b0100; walk_mask=4'b0010; end
            D: begin left_mask=4'b1100; end
            E: begin straight_mask=4'b0011; walk_mask=4'b1100; end
            F: begin straight_mask=4'b0010; left_mask=4'b0010; walk_mask=4'b1000; end
            G: begin straight_mask=4'b0001; left_mask=4'b0001; walk_mask=4'b0100; end
            H: begin left_mask=4'b0011; end
        endcase
    end

    wire [13:0] elapsed_ms = (emergency_mode == EM_RUN) ? emergency_ms : normal_ms;
    wire [13:0] half_ms = (emergency_mode == EM_RUN) ? 14'd7500 :
                          (cycle_night ? 14'd5000 : 14'd2500);
    wire blink_on = (elapsed_ms < half_ms) ||
                    (((elapsed_ms - half_ms) % 1000) >= 500);

    reg [3:0] green_out, left_out, yellow_out, red_out, walk_g_out, walk_r_out;

    always @* begin
        green_out=0; left_out=0; yellow_out=0; red_out=4'b1111;
        walk_g_out=0; walk_r_out=4'b1111;

        if (rst) begin
            if (show_yellow) begin
                yellow_out = straight_mask | left_mask;
                red_out = ~(straight_mask | left_mask);
            end else begin
                green_out = straight_mask;
                left_out = left_mask;
                red_out = ~(straight_mask | left_mask);
                walk_g_out = blink_on ? walk_mask : 4'b0000;
                walk_r_out = ~walk_mask;
            end
        end
    end

    assign {N_GREEN,S_GREEN,W_GREEN,E_GREEN} = green_out ^ {4{LED_ACTIVE_LOW}};
    assign {N_LEFT,S_LEFT,W_LEFT,E_LEFT} = left_out ^ {4{LED_ACTIVE_LOW}};
    assign {N_YELLOW,S_YELLOW,W_YELLOW,E_YELLOW} = yellow_out ^ {4{LED_ACTIVE_LOW}};
    assign {N_RED,S_RED,W_RED,E_RED} = red_out ^ {4{LED_ACTIVE_LOW}};
    assign {N_W_GREEN,S_W_GREEN,W_W_GREEN,E_W_GREEN} = walk_g_out ^ {4{LED_ACTIVE_LOW}};
    assign {N_W_RED,S_W_RED,W_W_RED,E_W_RED} = walk_r_out ^ {4{LED_ACTIVE_LOW}};

    traffic_lcd lcd0(clk, rst, tick_ms, hour, minute, second,
                     display_state, night_now, LCD_E, LCD_RS, LCD_RW, LCD_DATA);
endmodule

module traffic_button(
    input clk, rst, tick_ms, button_in,
    output reg pulse
);
    (* ASYNC_REG = "TRUE" *) reg sync0, sync1;
    reg stable;
    reg [4:0] count;

    always @(posedge clk or negedge rst) begin
        if (!rst) begin sync0<=0; sync1<=0; end
        else begin sync0<=button_in; sync1<=sync0; end
    end

    always @(posedge clk or negedge rst) begin
        if (!rst) begin stable<=0; count<=0; pulse<=0; end
        else begin
            pulse <= 0;
            if (tick_ms) begin
                if (sync1 == stable) count <= 0;
                else if (count == 19) begin
                    count <= 0;
                    stable <= sync1;
                    if (sync1) pulse <= 1;
                end else count <= count + 1'b1;
            end
        end
    end
endmodule

`timescale 1ns / 1ps

module traffic_lcd (
    input wire clk,
    input wire rst,
    input wire tick_ms,
    input wire [4:0] hour,
    input wire [5:0] minute,
    input wire [5:0] second,
    input wire [2:0] state_code,
    input wire night,
    output reg LCD_E,
    output reg LCD_RS,
    output wire LCD_RW,
    output reg [7:0] LCD_DATA
);
    assign LCD_RW = 1'b0;

    reg startup_done;
    reg [5:0] power_wait;
    reg initializing;
    reg [2:0] init_index;
    reg [5:0] frame_index;
    reg [1:0] bus_phase;
    reg [2:0] extra_wait;

    reg [4:0] snap_hour;
    reg [5:0] snap_minute;
    reg [5:0] snap_second;
    reg [2:0] snap_state;
    reg snap_night;

    reg [7:0] next_data;
    reg next_rs;
    reg [2:0] post_wait_ms;
    reg [3:0] column_index;

    function [7:0] time_character;
        input [3:0] column;
        input [4:0] hh;
        input [5:0] mm;
        input [5:0] ss;
        begin
            case (column)
                4'd0: time_character = "T";
                4'd1: time_character = "i";
                4'd2: time_character = "m";
                4'd3: time_character = "e";
                4'd4: time_character = " ";
                4'd5: time_character = ":";
                4'd6: time_character = " ";
                4'd7: time_character = 8'd48 + (hh / 5'd10);
                4'd8: time_character = 8'd48 + (hh % 5'd10);
                4'd9: time_character = ":";
                4'd10: time_character = 8'd48 + (mm / 6'd10);
                4'd11: time_character = 8'd48 + (mm % 6'd10);
                4'd12: time_character = ":";
                4'd13: time_character = 8'd48 + (ss / 6'd10);
                4'd14: time_character = 8'd48 + (ss % 6'd10);
                default: time_character = " ";
            endcase
        end
    endfunction

    function [7:0] state_character;
        input [3:0] column;
        input [2:0] code;
        input is_night;
        begin
            case (column)
                4'd0: state_character = "S";
                4'd1: state_character = "t";
                4'd2: state_character = "a";
                4'd3: state_character = "t";
                4'd4: state_character = "e";
                4'd5: state_character = ":";
                4'd6: state_character = " ";
                4'd7: state_character = 8'd65 + {5'd0, code};
                4'd8: state_character = " ";
                4'd9: state_character = "(";
                4'd10: state_character = is_night ? "n" : "d";
                4'd11: state_character = is_night ? "i" : "a";
                4'd12: state_character = is_night ? "g" : "y";
                4'd13: state_character = is_night ? "h" : ")";
                4'd14: state_character = is_night ? "t" : " ";
                4'd15: state_character = is_night ? ")" : " ";
                default: state_character = " ";
            endcase
        end
    endfunction

    always @* begin
        next_data = 8'h30;
        next_rs = 1'b0;
        post_wait_ms = 3'd1;
        column_index = 4'd0;

        if (initializing) begin
            case (init_index)
                3'd0: begin next_data = 8'h30; post_wait_ms = 3'd5; end
                3'd1: next_data = 8'h30;
                3'd2: next_data = 8'h30;
                3'd3: next_data = 8'h38;
                3'd4: next_data = 8'h08;
                3'd5: begin next_data = 8'h01; post_wait_ms = 3'd3; end
                3'd6: next_data = 8'h06;
                3'd7: next_data = 8'h0C;
                default: next_data = 8'h30;
            endcase
        end else begin
            if (frame_index == 6'd0) begin
                next_data = 8'h80;
            end else if (frame_index == 6'd17) begin
                next_data = 8'hC0;
            end else if (frame_index <= 6'd16) begin
                column_index = frame_index - 6'd1;
                next_rs = 1'b1;
                next_data = time_character(column_index, snap_hour,
                                           snap_minute, snap_second);
            end else begin
                column_index = frame_index - 6'd18;
                next_rs = 1'b1;
                next_data = state_character(column_index, snap_state,
                                            snap_night);
            end
        end
    end

    always @(posedge clk or negedge rst) begin
        if (!rst) begin
            LCD_E <= 1'b0;
            LCD_RS <= 1'b0;
            LCD_DATA <= 8'h00;
            startup_done <= 1'b0;
            power_wait <= 6'd0;
            initializing <= 1'b1;
            init_index <= 3'd0;
            frame_index <= 6'd0;
            bus_phase <= 2'd0;
            extra_wait <= 3'd0;
            snap_hour <= 5'd0;
            snap_minute <= 6'd0;
            snap_second <= 6'd0;
            snap_state <= 3'd0;
            snap_night <= 1'b0;
        end else if (tick_ms) begin
            if (!startup_done) begin
                if (power_wait == 6'd49) begin
                    startup_done <= 1'b1;
                    power_wait <= 6'd0;
                end else begin
                    power_wait <= power_wait + 6'd1;
                end
            end else begin
                case (bus_phase)
                    2'd0: begin
                        if (extra_wait != 3'd0) begin
                            extra_wait <= extra_wait - 3'd1;
                        end else begin
                            LCD_DATA <= next_data;
                            LCD_RS <= next_rs;
                            LCD_E <= 1'b0;
                            bus_phase <= 2'd1;
                        end
                    end

                    2'd1: begin
                        LCD_E <= 1'b1;
                        bus_phase <= 2'd2;
                    end

                    2'd2: begin
                        LCD_E <= 1'b0;
                        extra_wait <= post_wait_ms - 3'd1;
                        bus_phase <= 2'd0;

                        if (initializing) begin
                            if (init_index == 3'd7) begin
                                initializing <= 1'b0;
                                frame_index <= 6'd0;
                                snap_hour <= hour;
                                snap_minute <= minute;
                                snap_second <= second;
                                snap_state <= state_code;
                                snap_night <= night;
                            end else begin
                                init_index <= init_index + 3'd1;
                            end
                        end else if (frame_index == 6'd33) begin
                            frame_index <= 6'd0;
                            snap_hour <= hour;
                            snap_minute <= minute;
                            snap_second <= second;
                            snap_state <= state_code;
                            snap_night <= night;
                        end else begin
                            frame_index <= frame_index + 6'd1;
                        end
                    end

                    default: begin
                        LCD_E <= 1'b0;
                        bus_phase <= 2'd0;
                        extra_wait <= 3'd0;
                    end
                endcase
            end
        end
    end
endmodule