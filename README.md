# 在 FPGA 上逆向一顆沒有文件的觸控晶片

**DE2-115 + VEEK-MT 電容觸控面板：從零手寫 I2C 驅動，讀出觸控座標**

![按下螢幕上的圖形，FPGA 讀到觸控座標並觸發動畫](demo.gif)

*上圖：手指按到螢幕上的圖形，FPGA 讀到座標後觸發對應的動畫。整套系統是純 Verilog 電路，沒有 CPU、沒有作業系統。*

---

## 這是什麼

Terasic 的 VEEK-MT 是一片 800×480 的電容觸控螢幕模組，接在 DE2-115 FPGA 開發板上使用。螢幕會顯示，但觸控原本無法使用：要讀觸控座標，必須透過 I2C 跟面板上的觸控晶片溝通，而這顆晶片的通訊方式沒有任何可用的文件或原始碼。

這個 repo 是我把這段通訊方式摸清楚的成果，包含兩樣東西：

1. **一份逆向工程得到的介面規格書**：觸控晶片的位址、速度、讀取流程、座標格式，以及實作時會踩到的坑。照著它，可以用任何語言寫出自己的驅動。
2. **能在實機上運作的 Verilog 模組**：一個手寫的 I2C 主機，負責把觸控座標讀出來；另一個模組判斷手指是否按在螢幕上。

另外附上一篇完整的除錯紀錄，交代 24 個版本裡每一步怎麼想、怎麼驗證、哪些路是錯的。

## 為什麼要自己寫

正常情況下，用板廠提供的驅動就好。但這次每一條現成的路都走不通：

- 手上拿到的參考驅動檔 `i2c_touch_config.v` 已經損壞，打開是一堆亂碼。
- 光碟裡的官方驅動是加密 IP，看不到原始碼，而授權檔已經失效。
- 板子快閃記憶體裡有一份能動的燒錄檔，但 FPGA 燒錄檔無法反編譯回 Verilog。
- 觸控晶片是 Cypress CY8CTMG120-56，可是 Terasic 在晶片上燒的是自己的客製韌體，不是 Cypress 的標準版本，網路上找不到它的通訊格式。

所以只剩一條路：自己寫一個 I2C 主機，靠實際量測一點一點把協定試出來。由於 FPGA 上沒有螢幕輸出可以印除錯訊息，觀察手段只有板上的指撥開關、七段顯示器、LED，以及 Quartus 內建的邏輯分析儀 SignalTap。

## 做到哪裡

**已完成，並在實機上驗證：**

- 能穩定讀到觸控座標（X、Y），四個角的實測數值記錄在規格書裡，可拿來驗證自己的實作。
- 能可靠判斷手指是否按在螢幕上。
- 整合進課程專題後，按下螢幕上的圖形能觸發動畫（就是上面那張 GIF）。

**沒有做的：**

- 只支援單指。多指觸控的資料格式還沒解出來。
- 晶片回傳的 9 個位元組裡，有 3 個（rx1、rx7、rx8）意義不明。
- 只在這一塊板子上測過。換一塊韌體不同的模組，結果可能不一樣。

## 關鍵發現

下面是讓觸控能動的必要條件，少一項都讀不到座標。每一項的細節與可信度標記在[介面規格書](docs/觸控晶片_I2C介面規格書_逆向工程版.md)。

| 項目 | 結論 | 為什麼重要 |
|---|---|---|
| I2C 位址 | **0x08**（7-bit） | 交接文件寫的是 0x24。前 15 版都在對錯的位址講話，直到把 FPGA 改成位址掃描器才量到真值。 |
| 速度 | **約 1 kHz** | 標準的 100 kHz 在這片面板上讀不穩，4 kHz 能找到位址但讀座標時後段資料會掉。 |
| SCL 線 | **必須開漏（open-drain），並處理時脈延伸（clock stretching）** | 晶片收到位址後會把 SCL 壓低要主機等待。主機若用推挽輸出硬推 SCL，兩邊會互相干擾，讀到的位元全是亂的。這是整個專案的轉捩點（v19）。 |
| 讀取流程 | 先寫入暫存器指標 0x00，再連續讀 9 個位元組；每讀完一筆，把 `rx0 XOR 0x80` 寫回 0 號暫存器 | 先寫指標，資料才會對齊；寫回確認（握手），晶片才會持續送出新資料，否則讀一陣子就卡住。 |
| 座標格式 | `X = {rx3, rx4}`、`Y = {rx5, rx6}`，高位元組在前 | 實測範圍約 X 49–755、Y 33–408。 |
| 手指偵測 | 看**中斷線（INT）**，不要看座標 | 手指放開後，晶片會保留最後一筆座標，用座標判斷會以為手指還在。 |
| 中斷線去彈跳 | 一偵測到就判定按下，並維持約 150 ms，期間再偵測到就重新計時 | 這片面板的 INT 會間歇抖動，要求「連續穩定一段時間」的去彈跳方式永遠判定不到按下。 |

另一個值得一提的結論：Cypress 官方 Linux 驅動（cyttsp gen3）裡的整套開機初始化流程，對這顆客製韌體完全沒用，是這個專案最大的一條死路。最後只有座標的暫存器排列剛好跟 gen3 一樣。

## 怎麼使用

依你的目的，從不同地方開始：

- **想在自己的 DE2-115 + VEEK-MT 上用觸控**：把 [`rtl/`](rtl/) 的兩個模組接進你的頂層設計。接法、腳位要求與注意事項寫在 [`rtl/README.md`](rtl/README.md)。
- **想用別的平台（MCU、Linux、Python 等）驅動這片面板**：看[介面規格書](docs/觸控晶片_I2C介面規格書_逆向工程版.md)。第 5 節是不分語言的讀取步驟，第 9 節是 11 步實作檢查清單，第 4.3 節的實測數值可以拿來驗證解碼。
- **想知道這個協定是怎麼試出來的**：讀[除錯紀錄](docs/觸控螢幕從零到成功的工程之旅.md)。它從 FPGA、I2C 等基本概念講起，不需要先有硬體背景。

**請注意：** 這個 repo 只放我自己寫的模組。示範用的頂層設計（`camera.v`）與畫面動畫模組（`ltp_controller`）屬於課程提供的框架，沒有公開，所以這個 repo 無法直接編譯出上面 GIF 裡的完整系統。

## Repo 內容

| 路徑 | 內容 |
|---|---|
| [`rtl/i2c_touch_config.v`](rtl/i2c_touch_config.v) | I2C 主機觸控驅動：輪詢晶片、讀出並解碼 X/Y 座標 |
| [`rtl/TOUCH_DETECT.v`](rtl/TOUCH_DETECT.v) | 手指偵測：讀中斷線並去彈跳 |
| [`rtl/README.md`](rtl/README.md) | 模組介面與整合說明 |
| [`docs/觸控晶片_I2C介面規格書_逆向工程版.md`](docs/觸控晶片_I2C介面規格書_逆向工程版.md) | 逆向工程得到的介面規格書：暫存器對照、座標解碼、讀取步驟、實測數值；每條都標明是實測驗證、推測還是未知 |
| [`docs/觸控螢幕從零到成功的工程之旅.md`](docs/觸控螢幕從零到成功的工程之旅.md) | 除錯紀錄：v1 到 v24 每一版的假設、實驗與結果，附名詞解釋與各版本除錯介面對照表 |

## 工作方法

整個過程前後 24 個版本，燒錄下載了 60 次，單一個終端機工作階段就連續開了 3 天 6 小時。只用免費工具（Quartus 與內建的 SignalTap），沒有買邏輯分析儀，也沒有焊任何外接元件。幾個做法貫穿全程：

1. **相信量測，不相信文件。** 交接文件寫 0x24，自己掃描量到 0x08，以量到的為準。
2. **一次只驗證一個假設。** 每一版都設計成結果能在板上的開關、七段顯示器、LED 上直接看出來，對或錯一目了然。
3. **失敗的路也記下來。** cyttsp 開機流程、加外接上拉電阻的建議，最後都被實驗推翻，這些都留在除錯紀錄裡。

## 與 AI 協作的說明

這個專案由我主導，並與 AI（Anthropic Claude）協作完成。AI 參與提出假設、撰寫 Verilog 與分析波形；所有硬體實驗、量測與最終驗證都由我在實體板子上親手完成。過程中有幾次是實測結果推翻了 AI 的判斷（例如外接上拉電阻的建議、cyttsp 開機流程這條路），這些都如實記錄在除錯紀錄裡。

## 授權與智慧財產

- 本 repo 的 Verilog 原始碼、文件與量測數據皆為原創，以 [MIT License](LICENSE) 授權。
- 這是以教育與互通性為目的的獨立逆向工程，協定是透過觀察 I2C 匯流排上的外部行為重建的。repo 中**不包含**任何 Terasic 的加密 IP、原廠韌體、廠商手冊內容或第三方燒錄檔。

---

## English summary

**What this is.** The Terasic VEEK-MT is an 800×480 capacitive touch display for the DE2-115 FPGA board (Cyclone IV EP4CE115F29, 50 MHz). Its touch controller, a Cypress CY8CTMG120-56 PSoC, runs Terasic's custom firmware rather than stock Cypress TrueTouch, and its I2C protocol is undocumented. The reference driver I had was corrupt, the official IP core is encrypted with an expired license, and the working bitstream in flash cannot be decompiled. This repo contains the protocol I reverse-engineered by observing the bus, plus a hand-written Verilog I2C master that reads real coordinates from the panel.

**What's here.**

- [`docs/觸控晶片_I2C介面規格書_逆向工程版.md`](docs/觸控晶片_I2C介面規格書_逆向工程版.md): a host-side interface spec (register map, decode formulas, language-agnostic read sequence, measured test vectors), with every statement marked as measured, inferred or unknown.
- [`rtl/`](rtl/): `i2c_touch_config.v` (the I2C master and coordinate decoder) and `TOUCH_DETECT.v` (finger detection from the INT line).
- [`docs/觸控螢幕從零到成功的工程之旅.md`](docs/觸控螢幕從零到成功的工程之旅.md): the full debugging log across 24 versions, in Chinese.

The top-level design and the animation module shown in the demo are course-provided and not included, so the repo does not build the demo on its own.

**What it takes to read coordinates** (all required):

| | |
|---|---|
| 7-bit address | **0x08** (the handover notes said 0x24, which was wrong) |
| Bus speed | **~1 kHz**; 100 kHz fails on this panel |
| SCL | **open-drain with clock-stretching support**; the chip holds SCL low after its address, and a push-pull SCL fights it |
| Read | write register pointer 0x00, read 9 bytes, then write `rx0 ^ 0x80` back to register 0 as a handshake after every read |
| Coordinates | big-endian: `X = {rx3, rx4}`, `Y = {rx5, rx6}`; measured range about X 49–755, Y 33–408 |
| Finger present | use the **INT line**, not coordinates (the chip keeps the last coordinate after release) |
| Debounce | retriggerable one-shot of ~150 ms; a symmetric debounce never asserts on this noisy INT line |

The boot sequence from Cypress's Linux cyttsp gen3 driver does nothing on this firmware; only the coordinate register layout happens to match gen3. Single-touch only; multi-touch format and bytes rx1, rx7 and rx8 are still unknown.

**AI collaboration.** Human-directed, with AI assistance (Anthropic Claude) for hypotheses, Verilog drafting and waveform analysis. All experiments and final verification were done by the author on real hardware, and several AI suggestions were overturned by measurement, as the log records.

**License.** MIT. Independent, interoperability-oriented reverse engineering based on external bus observation; no proprietary vendor files are included.
