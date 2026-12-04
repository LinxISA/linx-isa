# 架构文档

面向架构的文档位于 `docs/architecture/` 下。

## 当前合约页面

- v0.58 当前页面：
  - `docs/zh/architecture/v0.58-architecture-contract.md`
- 机器可读权威来源：
  - `isa/v0.58/linxisa-v0.58.json`
- [PTO 0.59.1 同步候选](v0.59.1-pto-alignment.md)

## 架构决策

- [废弃两级执行扩展的 193 个编码形式及其 PTO 编码预留](linx-two-level-block-obsolescence.md)

## ISA 手册

- `docs/architecture/isa-manual/`
  - AsciiDoc ISA 手册源和生成的 PDF。

## 出版双语手册面

已发布的文档站点现在具有比 AsciiDoc 更广泛的手册层次结构
仅手册：

- 在 `docs/background/`、`docs/compiler/` 下导入 ISA/出版物页面，
  和扩展的 `docs/isa/` 树，
- `docs/zh/`下的中文镜像，具有路径奇偶校验，
- 现有生成的`docs/isa/groups/`和`docs/isa/instructions/`
  保留为附录/参考而不是主要手册主页。

规范规则没有改变：影响架构的行为仍然存在
由英语 v0.58 合同页面和英语 AsciiDoc 手册拥有。
导入/手动层次结构页面是主要发布的叙述表面，
但它们必须与这些规范来源保持同步。

## 治理说明

- 灵犀Arch 页面是启动和门的规范架构合约。
- v0.58 是唯一活动配置；其源文件不得恢复已退休兼容拼写或归档原始片段。
- 任何影响架构的更改都必须首先更新 灵犀Arch，然后再实施。
- 规范之前的草稿笔记和研究笔记仅保留用于历史记录，不得用作实时合约。
- 当规划页面定义下一次合同冻结的分阶段路径时，它们可以与规范页面并存；它们必须明确说明它们是否规范。

## 开发候选

- [GQM 命令编码、Reg5 操作数和 Sail 执行](gqm-function-encoding.md)
