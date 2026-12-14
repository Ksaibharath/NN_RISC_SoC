# NN-RISC SoC: 64-bit RISC-V Processor with a Neural Network Accelerator

A Verilog RTL project that integrates a small RV64-style processor and a memory-mapped neural-network accelerator in a System-on-Chip (SoC). The processor executes a hand-assembled program that starts the accelerator, polls its completion status, and reads the predicted class.

> **Implementation status:** This repository contains the RTL integration and a simulation testbench. The accelerator's image memory can be loaded, but its weight and bias memories do not currently have initialization or a software-loading path. Therefore, the repository should be treated as an RTL prototype/integration exercise, not yet as a verified digit-classification system with trained model parameters.

## Contents

- [Highlights](#highlights)
- [System architecture](#system-architecture)
- [Architecture walkthrough](#architecture-walkthrough)
- [Neural-network computation](#neural-network-computation)
- [Memory map](#memory-map)
- [Repository structure](#repository-structure)
- [Simulation](#simulation)
- [Current limitations](#current-limitations)
- [Suggested next steps](#suggested-next-steps)

## Highlights

- 64-bit datapath and 32-bit instruction encoding in the processor core.
- Register file with 32 architectural registers; reads of `x0` return zero and writes to `x0` are suppressed.
- Combinational ALU supporting add, subtract, bitwise operations, comparisons, and shifts.
- Instruction ROM containing a short accelerator-control program.
- Memory-mapped control, status, result, and image-input address regions.
- Sequential neural-network datapath using a shared signed 8-bit multiply-accumulate (MAC) unit.
- Hidden-layer ReLU/clamp stage and output argmax selection.
- Testbench that supplies a synthetic 28 × 28 input image directly to accelerator image memory.

## System architecture

The design is organized into four visible hardware blocks: **instruction memory**, **RV64-style processor**, **SoC bus**, and **neural-network accelerator**. The `soc_top` module wires these blocks together. The diagram below separates the instruction path from the data/control path so that each connection is easy to follow.

### Top-level SoC block diagram

```mermaid
flowchart TB
    CLK([Clock])
    RST([Reset])

    subgraph SOC[NN-RISC SoC — soc_top]
        direction TB
        IMEM["Instruction ROM<br/>imem.v<br/>256 × 32-bit"]
        CPU["64-bit RISC-V CPU<br/>riscv64_core.v<br/>PC • Decode • Register File • ALU"]
        BUS["SoC Bus and Address Decoder<br/>soc_bus.v<br/>DRAM • NN registers • Image write interface"]
        NN["Neural Network Accelerator<br/>nn_accelerator.v<br/>FSM • Memories • Shared MAC • ReLU • Argmax"]

        IMEM -->|"Instruction data [31:0]"| CPU
        CPU -->|"Instruction address [31:0]"| IMEM
        CPU -->|Load/store request: addr, wdata, we, re, funct3| BUS
        BUS -->|"Read data [63:0]"| CPU
        BUS -->|Start + image write signals| NN
        NN -->|"Done + result [3:0]"| BUS
    end

    CLK --> CPU
    CLK --> BUS
    CLK --> NN
    RST --> CPU
    RST --> BUS
    RST --> NN
    NN -->|done| DONE["nn_done_led"]
    NN -->|"class [3:0]"| RESULT["nn_result_led[3:0]"]
```

**How to read the diagram**

- **Instruction path:** the CPU sends its program counter to the instruction ROM, which returns one 32-bit instruction.
- **Data path:** the CPU sends load/store requests to the bus; the bus returns 64-bit read data.
- **Accelerator path:** the bus decodes control-register writes and image-window writes, then connects those signals to the accelerator.
- **Feedback path:** the accelerator returns its `done` flag and 4-bit result to the bus. The top module also drives these signals to the output LEDs.

### CPU core — internal datapath

```mermaid
flowchart LR
    PC["Program Counter<br/>64-bit"] -->|"PC[31:0]"| ROM["Instruction ROM"]
    ROM -->|32-bit instruction| DEC["Instruction decode<br/>opcode • rd • rs1 • rs2<br/>funct3 • immediate fields"]
    DEC --> RF["Register File<br/>32 × 64-bit<br/>2 read ports / 1 write port"]
    RF -->|rs1_data| ALU["64-bit ALU"]
    RF -->|rs2_data| ALU
    DEC -->|ALU control / immediate| ALU
    ALU -->|address for load/store| BUS["SoC bus"]
    ALU -->|ALU result| WB["Write-back selection"]
    BUS -->|load data| WB
    DEC -->|PC + 4 / jump target| NEXT["Next-PC selection"]
    ALU -->|branch comparison inputs| NEXT
    NEXT --> PC
    WB -->|rd_wdata + rd_we| RF
    RF -->|store data| BUS
```

The core is a simple, non-pipelined implementation. This view is a functional datapath overview; branch comparisons are performed in the core's decode/control logic using the register-file outputs.

### Neural-network accelerator — internal datapath

```mermaid
flowchart TB
    START([start]) --> FSM["Control FSM<br/>IDLE • hidden layer • output layer<br/>ARGMAX • DONE"]

    subgraph MEM[On-chip accelerator memories]
        direction LR
        IMG["Image memory<br/>784 × signed 8-bit"]
        W1["Hidden weights<br/>784 × 16 × signed 8-bit"]
        B1["Hidden biases<br/>16 × signed 32-bit"]
        H["Hidden activations<br/>16 × signed 8-bit"]
        W2["Output weights<br/>16 × 10 × signed 8-bit"]
        B2["Output biases<br/>10 × signed 32-bit"]
        SCORE["Output scores<br/>10 × signed 32-bit"]
    end

    FSM -->|read indices / control| IMG
    FSM -->|read indices / control| W1
    FSM -->|read index| B1
    IMG -->|"pixel x[i]"| MAC["Shared MAC unit<br/>signed 8-bit × signed 8-bit<br/>32-bit accumulator"]
    W1 -->|"weight w1[h,i]"| MAC
    MAC -->|accumulator| HADD["Add hidden bias<br/>shift right by 8<br/>ReLU + clamp to 0…127"]
    B1 --> HADD
    HADD -->|"activation a[h]"| H

    FSM -->|output-layer indices| H
    H -->|"activation a[j]"| MAC2["Shared MAC unit<br/>(reused for output layer)"]
    W2 -->|"weight w2[o,j]"| MAC2
    MAC2 -->|accumulator| OADD["Add output bias"]
    B2 --> OADD
    OADD -->|"score y[o]"| SCORE
    FSM -->|scan scores| ARG["Argmax<br/>select highest score index"]
    SCORE --> ARG
    ARG -->|4-bit class result| RESULT["result[3:0]<br/>done"]
    FSM -->|controls clear / enable| MAC
    FSM -->|controls clear / enable| MAC2
```

The MAC is **one shared hardware unit reused over time** for both layers, not two physically separate MACs. `MAC2` in the drawing represents the same `mac_unit` during the output-layer phase.

### Main execution path

1. After reset, the processor fetches instructions from `imem`.
2. The program writes `1` to the accelerator control register at `0x1000`.
3. The bus generates the `nn_start` pulse.
4. The accelerator performs hidden-layer and output-layer calculations.
5. The processor repeatedly reads the status register at `0x1004` until `nn_done` is asserted.
6. The processor reads the 4-bit class result from `0x1008`.
7. `soc_top` exposes accelerator completion and result on `nn_done_led` and `nn_result_led`.

## Architecture walkthrough

### 1. RISC-V processor core

Source: `rtl/new/riscv64_core.v`

The core contains a program counter, instruction-field extraction, immediate generation, opcode-based control logic, a register file, and an ALU. It provides instruction and data-memory interfaces to the rest of the SoC.

The implemented instruction groups include:

- Upper-immediate and PC-relative operations: `LUI`, `AUIPC`.
- Control flow: `JAL`, `JALR`, and conditional branches (`BEQ`, `BNE`, signed and unsigned comparisons).
- Loads and stores: byte, halfword, word, and doubleword forms as represented by the load/store logic.
- Immediate ALU operations: arithmetic, comparisons, logical operations, and shifts.
- Register-register ALU operations: arithmetic, comparisons, logical operations, and shifts.

This is a project-specific subset of RV64I behavior; it is not a complete, compliance-tested RISC-V implementation. The core uses a simple, non-pipelined fetch/decode/execute style datapath.

### 2. Register file

Source: `rtl/new/regfile.v`

- 32 registers, each 64 bits wide.
- Two combinational read ports and one synchronous write port.
- Register `x0` always reads as zero; writes to register zero are ignored.
- The register array is initialized to zero in an RTL `initial` block.

### 3. ALU

Source: `rtl/new/alu.v`

The 64-bit ALU supports:

| Operation | Function |
|---|---|
| ADD / SUB | Addition and subtraction |
| AND / OR / XOR | Bitwise logic |
| SLT / SLTU | Signed and unsigned less-than |
| SLL / SRL / SRA | Logical left, logical right, arithmetic right shifts |

The `zero` output is asserted when the ALU result is zero. Branch decisions in the current core are made directly from register comparisons.

### 4. Instruction memory

Source: `rtl/new/imem.v`

A 256-word instruction ROM stores a hand-assembled program. The program initializes the accelerator control value, starts inference, polls the status bit, reads the result, and then enters a self-branching halt loop. Unused ROM words are filled with NOP instructions.

### 5. SoC bus and memory map

Source: `rtl/new/soc_bus.v`

The bus decodes processor data addresses. It provides a small byte-wide DRAM array for addresses below `0x1000`, accelerator control/status/result registers, and a write interface for image bytes.

### 6. Neural network accelerator

Source: `rtl/new/nn_accelerator.v`

The accelerator uses a finite-state machine to process a configurable network with default dimensions:

- Input: 784 signed 8-bit values (28 × 28 image)
- Hidden layer: 16 neurons
- Output layer: 10 classes

The datapath uses one shared MAC unit sequentially rather than instantiating a separate multiplier/accumulator for every neuron. The FSM iterates over input values for each hidden neuron, applies the hidden bias and ReLU/clamping, then iterates over hidden values for each output neuron. It finally selects the largest output score.

### 7. MAC unit

Source: `rtl/new/mac_unit.v`

The MAC multiplies two signed 8-bit operands to produce a signed 16-bit product, sign-extends that product, and adds it to a signed 32-bit accumulator. It supports synchronous clear control within its clocked process and asynchronous active-high reset.

## Neural-network computation

The FSM processes the network sequentially. For each hidden neuron, it accumulates 784 pixel-weight products, adds the corresponding bias, shifts the result right by eight bits, and applies ReLU with positive saturation at 127. It then computes each of the 10 output scores from the 16 hidden activations and selects the index of the largest score.

```mermaid
flowchart TD
    A([start]) --> B[Initialize hidden neuron h]
    B --> C[Clear shared MAC accumulator]
    C --> D[MAC: image pixel × hidden weight]
    D --> E{All 784 inputs processed?}
    E -- No --> D
    E -- Yes --> F[Add hidden bias]
    F --> G[Arithmetic shift right by 8]
    G --> H[ReLU and clamp to 0…127]
    H --> I{All 16 hidden neurons done?}
    I -- No --> B
    I -- Yes --> J[Initialize output class o]
    J --> K[Clear shared MAC accumulator]
    K --> L[MAC: hidden activation × output weight]
    L --> M{All 16 hidden values processed?}
    M -- No --> L
    M -- Yes --> N[Add output bias and store score]
    N --> O{All 10 output classes done?}
    O -- No --> J
    O -- Yes --> P[Argmax over 10 scores]
    P --> Q[Publish 4-bit result and assert done]
```

For hidden neuron `h`, the intended accumulation is:

$$
S_h = b^{(1)}_h + \sum_{i=0}^{783} x_i w^{(1)}_{h,i}
$$
The hidden activation is formed by shifting the sum right by eight bits and applying a ReLU-style zero floor and positive saturation to 127:

$$
a_h = \operatorname{clip}_{[0,127]}(S_h \;\text{arithmetic-shift-right}\; 8)
$$
For output class `o`:

$$
y_o = b^{(2)}_o + \sum_{j=0}^{15} a_j w^{(2)}_{o,j}
$$
The result is the index of the greatest output score:

$$
\text{class} = \operatorname{argmax}_{o \in [0,9]} y_o
$$
These equations describe the intended datapath in the RTL. Actual predictions require valid, trained weights and biases to be loaded into the accelerator memories.

## Memory map

| Address | Name | Access / behavior |
|---|---|---|
| `0x0000–0x0FFF` | DRAM region | Byte-addressed storage; load/store behavior is selected using `funct3`. |
| `0x1000` | `NN_CTRL` | A store uses `wdata[0]` to request accelerator start. The bus generates `nn_start`. |
| `0x1004` | `NN_STATUS` | Read returns `nn_done` in bit 0. |
| `0x1008` | `NN_RESULT` | Read returns the 4-bit predicted class in bits `[3:0]`. |
| `0x2000–0x230F` | Image input window | Stores are forwarded as image-memory writes; 784 byte locations are covered. |

The image write address is derived from `addr[9:0]`, and the low byte of the processor write data is sent to the accelerator. The current testbench bypasses this bus path and writes the accelerator's image memory hierarchically.

## Repository structure

```text
NN_RISC_SoC-main/
├── README.md
├── constraints/
│   └── new/
│       └── constraints.xdc
├── rtl/
│   └── new/
│       ├── alu.v
│       ├── imem.v
│       ├── mac_unit.v
│       ├── nn_accelerator.v
│       ├── regfile.v
│       ├── riscv64_core.v
│       ├── soc_bus.v
│       └── soc_top.v
└── tb/
    └── new/
        └── tb_soc_top.v
```

| File | Responsibility |
|---|---|
| `alu.v` | 64-bit arithmetic and logic operations |
| `regfile.v` | 32 × 64-bit register file |
| `riscv64_core.v` | Processor datapath, instruction decode, control, and PC update |
| `imem.v` | Hand-assembled instruction ROM |
| `soc_bus.v` | Data-memory access and accelerator address decoding |
| `mac_unit.v` | Signed multiply-accumulate datapath |
| `nn_accelerator.v` | Neural-network FSM, memories, activation, and argmax |
| `soc_top.v` | Top-level SoC integration and result outputs |
| `tb_soc_top.v` | Simulation clock/reset, synthetic image preload, and completion monitor |
| `constraints.xdc` | FPGA constraints file; currently empty in this project snapshot |

## Simulation

The testbench is `tb/new/tb_soc_top.v`, and the simulation top is `tb_soc_top`.

### Option A: Icarus Verilog

Run these commands from the repository root (the directory containing `rtl/` and `tb/`):

```bash
iverilog -g2012 -s tb_soc_top -o sim_out \
  rtl/new/alu.v \
  rtl/new/imem.v \
  rtl/new/mac_unit.v \
  rtl/new/nn_accelerator.v \
  rtl/new/regfile.v \
  rtl/new/riscv64_core.v \
  rtl/new/soc_bus.v \
  rtl/new/soc_top.v \
  tb/new/tb_soc_top.v

vvp sim_out
```

The testbench generates a 40 MHz clock, applies reset, writes a synthetic 784-element pattern directly into `DUT.u_nn.img_mem`, and waits for `nn_done_led`. It prints the completion cycle and the 4-bit result when completion is observed.

### Option B: Vivado Simulator

1. Create or open a Vivado RTL project.
2. Add all Verilog files under `rtl/new/` as design sources.
3. Add `tb/new/tb_soc_top.v` as a simulation source.
4. Set `tb_soc_top` as the simulation top.
5. Run behavioral simulation and inspect `nn_done_led`, `nn_result_led`, the accelerator FSM state, and MAC accumulator.

No board pin constraints are provided in the current `constraints.xdc`; add device-specific clock and I/O constraints before attempting FPGA implementation.

## Current limitations

The following points are visible in the supplied RTL and should be addressed before treating the design as a working inference SoC:

1. **Weights and biases are not initialized.** `w1_mem`, `b1_mem`, `w2_mem`, and `b2_mem` have no initialization or loading interface in the current accelerator. Uninitialized simulation values can propagate through the MAC, output scores, and argmax result.
2. **No model-training or parameter-export flow is included.** There is no training script, dataset pipeline, quantization/export utility, or generated memory initialization file in the supplied archive.
3. **The testbench bypasses the processor/bus image-loading path.** It writes `DUT.u_nn.img_mem` directly rather than issuing stores to the image input address window.
4. **The processor program is fixed in RTL.** The instruction ROM contains a small hand-assembled accelerator-control sequence, not a general software boot flow.
5. **The processor implements only a subset of RV64I.** Instruction coverage and architectural corner cases have not been demonstrated by a compliance test suite.
6. **The XDC file is empty.** FPGA timing, clock, and pin constraints still need to be added for a target board/device.
7. **Verification is limited.** The supplied testbench uses one synthetic input pattern and checks for completion; it does not compare the predicted class against a known-good software reference.

## Suggested next steps

1. Add a defined weight/bias loading mechanism (for example, `$readmemh` files for simulation and a bus-accessible parameter memory for runtime loading).
2. Build a small software reference model and export weights using the exact signed 8-bit format, accumulator width, bias scaling, and right-shift behavior used by the RTL.
3. Add directed unit testbenches for the ALU, register file, MAC, bus address decoder, and accelerator FSM.
4. Add end-to-end tests with known inputs and expected class outputs; include reset, repeated-start, and boundary-value cases.
5. Exercise image loading through processor stores to `0x2000–0x230F`, rather than only using hierarchical testbench writes.
6. Add FPGA-specific XDC constraints and run synthesis, timing analysis, and resource utilization reports.
7. Document measured latency, maximum clock frequency, resource usage, and classification accuracy only after those values have been measured.

## License

No license file was included in the supplied project archive. Add a `LICENSE` file if you intend to publish or distribute this project under an open-source license.
