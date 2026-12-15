# RTL 模組說明

這裡有兩個模組，合起來提供「手指在不在」和「手指在哪裡」：

| 檔案 | 作用 | 用到的腳位 |
|---|---|---|
| [`i2c_touch_config.v`](i2c_touch_config.v) | I2C master，週期性讀取觸控晶片，輸出原始 X/Y 座標 | 觸控 SCL、SDA |
| [`TOUCH_DETECT.v`](TOUCH_DETECT.v) | 讀 INT 腳，輸出去抖過的「有手指」訊號 | 觸控 INT（低電位有效） |

兩者互相獨立：座標告訴你位置，`TOUCH_DETECT` 告訴你現在是否真的有人在按。請用後者判斷按下與放開，因為晶片在手指離開後仍會保留最後一筆座標。

## 整合範例

```verilog
// Touch pins in the top level. SCL MUST be inout: the driver reads SCL back
// to detect clock stretching.
inout  TOUCH_I2C_SCL;
inout  TOUCH_I2C_SDA;
input  TOUCH_INT_n;

wire       touch_ready;     // 1-cycle pulse after each read
wire [9:0] touch_x;         // raw X, measured ~49..755
wire [8:0] touch_y;         // raw Y, measured ~33..408
wire [7:0] touch_status;    // [4] valid [3] heartbeat [1] stretch seen [0] ack
wire       finger;          // 1 = finger down (held ~150 ms after release)

i2c_touch_config u_touch (
    .iCLK            (CLOCK_50),
    .iRSTN           (KEY[0]),
    .iTRIG           (1'b0),      // unused
    .iSW             (18'd0),     // unused
    .oREADY          (touch_ready),
    .oREG_X1         (touch_x),
    .oREG_Y1         (touch_y),
    .oREG_X2         (),          // always 0, multi-touch not supported
    .oREG_Y2         (),
    .oREG_TOUCH_COUNT(),
    .oREG_GESTURE    (touch_status),
    .I2C_SCLK        (TOUCH_I2C_SCL),
    .I2C_SDAT        (TOUCH_I2C_SDA)
);

TOUCH_DETECT u_detect (
    .iCLK          (CLOCK_50),
    .iRST_n        (KEY[0]),
    .iTOUCH_INT_n  (TOUCH_INT_n),
    .oTOUCH_detect (finger)
);
```

範例的註解刻意用英文：Quartus 遇到 Verilog 檔裡的中文註解可能編譯失敗。

腳位名稱（`CLOCK_50`、`KEY[0]`、`TOUCH_*`）請換成你專案中的名稱與 pin assignment。燒錄後請把板子斷電再上電一次，讓觸控晶片從乾淨狀態開始。

## `i2c_touch_config`

### 輸出

| 埠 | 寬度 | 內容 |
|---|---|---|
| `oREADY` | 1 | 每完成一輪「讀取 + 確認」拉高一個時脈，約每 141 ms 一次 |
| `oREG_X1` | 10 | X = `{rx3[1:0], rx4}` |
| `oREG_Y1` | 9 | Y = `{rx5[0], rx6}` |
| `oREG_TOUCH_COUNT` | 8 | 原始 `rx2`，意義未完全確認，僅供觀察 |
| `oREG_GESTURE[4]` | 1 | 座標有效：`rx3[7:4] == 0`。沒有觸控時晶片回 0xFF，此位為 0 |
| `oREG_GESTURE[3]` | 1 | 心跳，約 1.5 Hz 閃爍，接 LED 可確認模組在跑 |
| `oREG_GESTURE[1]` | 1 | 本輪偵測到晶片壓低 SCL（clock stretching） |
| `oREG_GESTURE[0]` | 1 | 確認寫入時，晶片對位址位元組回了 ACK |
| `oREG_X2` / `oREG_Y2` | 10 / 9 | 固定為 0 |

`iTRIG` 和 `iSW` 沒有用到，保留是為了相容原本頂層的接法。埠名（包括 `oREG_GESTURE`）沿用原本頂層的接法，`oREG_GESTURE` 實際放的是上表的狀態位元，跟手勢無關。

### 時序參數（以 50 MHz 時脈計）

| 參數 | 值 | 效果 |
|---|---|---|
| `TICK_DIV` | 10000 | 每 0.2 ms 一個節拍；一個 bit 用 5 個節拍，所以 SCL 約 1 kHz |
| `POLL_GAP` | 60000 | 兩輪讀取之間的間隔 1.2 ms |
| `STRETCH_MAX` | 100 | 晶片壓住 SCL 最多等 100 個節拍（20 ms），超過就不再等 |
| `DEV_ADDR` | 0x08 | 7-bit I2C 位址 |
| `NUM_REG` | 9 | 每輪讀 9 個位元組（rx0–rx8） |

一個 bit 分 5 個節拍（設定 SDA → 維持 → 拉高 SCL → 等 SCL 真的變高並取樣 → 拉低 SCL），保證 SDA 只在 SCL 為低時變化。

### 每一輪做的事

1. START → 寫位址 0x10 → 寫暫存器指標 0x00
2. repeated START → 讀位址 0x11 → 連續讀 9 個位元組，最後一個回 NACK → STOP
3. START → 寫位址 0x10 → 寫 0x00 → 寫 `rx0 ^ 0x80`（確認）→ STOP
4. 拉高 `oREADY`，等 1.2 ms 後重來

`sim/tb_i2c_timing.v` 在沒有接晶片的情況下量到：一輪 141 ms、138 個 SCL 週期、平均 SCL 979 Hz。

## `TOUCH_DETECT`

- 先用兩級正反器同步 INT 訊號。
- INT 一變低就立刻輸出 1，並把計時器設成 `HOLD_CYCLES`（7,500,000 個時脈，約 150 ms）。
- 只要 INT 又變低就重新計時；INT 持續為高超過 150 ms 才輸出 0。

為什麼不用一般的對稱去抖：這片面板按壓時 INT 會間歇跳動，對稱去抖要求訊號穩定一段時間才認定，結果一直被打斷，永遠判定不到「按下」。改成可重觸發的保持時間後，短暫跳動會被蓋過。

代價是放開後要再等約 150 ms 才會判定放開。需要更快反應可以調小 `HOLD_CYCLES`，但太小會讓按壓中途誤判為放開。
