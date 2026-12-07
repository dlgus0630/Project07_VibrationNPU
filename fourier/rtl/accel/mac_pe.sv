//------------------------------------------------------------
// mac_pe : signed INT8 곱셈-누산기 하나 (NPU PE)
// 영역 : 데이터 (accel). 기준 구성 코드다.
// 기준 : reference/verilog_2026-09/rtl/mac_pe.v와 포트 동작이 클럭 단위로 같다.
// 동작 : rst가 가장 우선해 acc = 0. 다음으로 clear가 bias를 싣고,
//        enable이면 acc에 x × weight(INT16, 부호 확장)를 더한다. INT32 범위를 넘으면 wrap한다.
// 기준 구성의 동작을 지키기 위해 데이터 영역이지만 acc 리셋을 그대로 둔다.
//------------------------------------------------------------
`timescale 1ns/1ps
module mac_pe
    import vibration_types_pkg::*;
(
    input  logic   clk,
    input  logic   rst,
    input  logic   clear,
    input  logic   enable,
    input  int8_t  x,
    input  int8_t  weight,
    input  int32_t bias,
    output int32_t acc
);

    int16_t product;

    always_comb begin : product_proc
        product = x * weight;
    end

    always_ff @(posedge clk) begin : acc_proc
        if (rst) begin
            acc <= '0;
        end else if (clear) begin
            acc <= bias;
        end else if (enable) begin
            acc <= acc + int32_t'(product);
        end
    end

endmodule : mac_pe
