# Linx GQM：原位升级 QPUSH 与 QPOP（开发候选）

本版直接修订原 HL.Q 家族。QPUSH 保留 Func=1，改为三个源、一个目的，一次入队一个完整的 16B 元素。QPOP 保留 Func=2，取出相同的两个双字并报告状态。独立 HL.QMT 退出本版；初始化和余量查询使用 Func=4 和 Func=5。这个变化需要软件针对新 ABI 重新汇编。旧机器字在新旧版本间可能具有不同含义。[英文设计](../../architecture/gqm-function-encoding.md) · `isa/candidates/gqm-func-v1/opcodes/lx_hl48.opc`

## 操作数与效果

| Func[30:28] | 候选汇编 | 一次成功提交的效果 |
|---|---|---|
| 1 | `HL.QPUSH [base], low, high, ->status` | 捕获三个源，将一个 128 位元素追加到队尾，状态返回剩余空槽数 |
| 2 | `HL.QPOP [base], ->status, low, high` | 移除队首的一个 128 位元素，依次发布状态、低字、高字 |
| 4 | `HL.QINIT [base], config, ->status` | 建立空队列；状态报告容量字节数，等于槽数乘 16 |
| 5 | `HL.QRMNCNT [base], ->status, count` | 保持队列内容，返回剩余空槽数 |

**复用 Linx `L.CASDP` 的双字数据定义。** 低、高双字分别由独立 Reg5 显式指定；`entry[63:0] = low`，`entry[127:64] = high`。元素首地址存放低字，偏移 8 字节存放高字。QPUSH 的成功条件是有空槽。它只返回队列状态；CASDP 用于条件替换的比较输入和旧值返回属于 CASDP 自己的语义。写入两个双字和推进 tail 构成一次可观察的入队。只对元素做一次 128 位 CAS 仍需解决 tail 的发布和并发消费者的可见性。`isa/inst/misa_l/L.CASDP.md`

原提案 #358 的 WSE 请求字为 8B。本次修订把 FIFO 元素明确为 16B，状态字独立于这 16B。若要承载原 WSE 请求，软件与 SA 仍需约定高字的用途。#437 没有给 16B 元素分配正式的 `qdat_size`；测试内存布局只用于验证。[PTO #437](https://github.com/PTO-ISA/pto-spec/issues/437) · [TileOP #358](https://github.com/LinxISA/Linx-TileOP-API/issues/358)

## 编码、Reg5 与顺序

机器指令沿用 HL48 根 `0x007d000e`。16B 表示每个 FIFO 元素的有效数据字节数。描述符独立占用 64B，其基址要求 64B 对齐。

| 位段 | 用途 |
|---|---|
| 47:44、43 | 47:44 固定零；43 为宽度位，0 表示 16B，1 保留 |
| 42、41 | 分别为 `aq`、`rl`，沿用标量原子指令次序语义 |
| 40:36 | PUSH 的 low 源、POP 的 high 目的、INIT 的配置源；查询固定为零 |
| 35:31、30:28、27:23 | 分别为描述符基址源、Func、状态目的 |
| 22:16、10:0 | 分别固定为 `0x7d`、`0x00e` |
| 15:11 | PUSH 的 high 源、POP 的 low 目的、查询的 count 目的；INIT 固定为零 |

源选择符 0 读零，1–23 读 R1–R23，24–27 读 T#1–T#4，28–31 读 U#1–U#4。目的选择符 0 和 24–29 丢弃，1–23 写普通寄存器，30 写 `->u`，31 写 `->t`。high 和 low 无须相邻，可以一个取 T、另一个取 U。执行前检查并快照全部有效源。POP 三个目的均为 `->t` 时，最后 T#1 是 high、T#2 是 low、T#3 是 status；普通目的寄存器重叠时，以最后一次写入为准。

跨核可使用 `HL.QPUSH.inter.rl [R2], T#1, U#1, ->u`，对应机器字 `0x03811f7de00e0a1f`。裸形式沿用 Private 默认，显式 private、intra、inter 前缀为 `0x081f`、`0x091f`、`0x0a1f`。前缀让机器指令占 8B，每个 FIFO 元素仍为 16B。producer 用 release PUSH，consumer 用 acquire POP；前序 Tile 写块的 release 仍是 `B.CATR rl`。

## 状态与验证

状态字 63:62 为结果，0 表示成功，1 用于满或空，2 用于缺失或损坏，3 保留；12:0 是对应操作的计数。满队列拒绝写入两个半字，空 POP 返回空状态和两个零。描述符、低字、高字须完成故障预检后再发布。即使低字位置可写，只要高字触发页故障，原低字、tail 和状态目的都要保持。POP 故障也须保持 head 和全部目的。

Sail 按同一上下文捕获源，向内存后端提交带既有 scope、aq、rl 的请求；后端在阻塞时可重试，成功提交才依次写回并前进 6 或 8 字节。描述符的位级布局、槽位定位和 INIT 配置字仍是待冻结的后端合同。测试覆盖双字 FIFO、环回、寄存器与 ClockHands 别名和故障前无效果。64B 数据形式仍需八个数据字和独立状态目的的绑定。`isa/candidates/gqm-func-v1/README.md`
