# Formal Verification With the Certora Prover, From Solidity to Solver

```solidity
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

contract MiniVault {
    address public constant ALICE = address(0xA11CE);
    address public constant BOB = address(0xB0B);

    mapping(address => uint256) private balances;
    uint256 public totalDeposits;

    modifier onlyKnownUser() {
        require(msg.sender == ALICE || msg.sender == BOB, "unknown user");
        _;
    }

    function deposit() external payable onlyKnownUser {
        balances[msg.sender] += msg.value;
        totalDeposits += msg.value;
    }

    function withdraw(uint256 amount) external onlyKnownUser {
        require(balances[msg.sender] >= amount, "not enough balance");

        balances[msg.sender] -= amount;
        totalDeposits -= amount;

        payable(msg.sender).transfer(amount);
    }

    function transferCredit(address to, uint256 amount) external onlyKnownUser {
        require(to == ALICE || to == BOB, "unknown receiver");
        require(balances[msg.sender] >= amount, "not enough balance");

        balances[msg.sender] -= amount;
        balances[to] += amount;

        // BUG: moving internal credit should not change totalDeposits.
        totalDeposits += amount;
    }

    function balanceOf(address user) external view returns (uint256) {
        return balances[user];
    }
}
```

This contract is small enough to fit in one screen, but it is not a toy in the usual sense. It has real state. It has two users. It accepts Ether. It sends Ether back out. It also has an internal transfer function, which changes who owns credit inside the vault without moving Ether in or out of the vault.

That last sentence is the important one.

If Alice deposits 10, the vault should remember:

```text
Alice balance = 10
Bob balance   = 0
totalDeposits = 10
```

If Alice transfers 4 internal credits to Bob, no Ether enters the vault and no Ether leaves the vault. The vault should remember:

```text
Alice balance = 6
Bob balance   = 4
totalDeposits = 10
```

But the contract does this:

```solidity
totalDeposits += amount;
```

So after Alice transfers 4 to Bob, the vault says:

```text
Alice balance = 6
Bob balance   = 4
totalDeposits = 14
```

The two user balances still add up to 10. The vault's total says 14. The contract has invented accounting history that never happened.

This is exactly the kind of bug formal verification is good at finding.

Formal verification means checking a program against a precise rule by turning both the program and the rule into logic. Logic here does not mean "good reasoning" in the everyday sense. It means a mathematical question with a yes-or-no shape, such as:

```text
Is there any possible execution where totalDeposits is not equal to
Alice's balance plus Bob's balance?
```

For this contract, the answer is yes. Alice can deposit. Alice can transfer credit to Bob. The contract can end in an impossible accounting state.

The rest of this article follows that example all the way down. We will start with what a user writes. Then we will walk through what the Certora Prover actually does internally, using the source code in this repository as the guide.

The aim is not just to learn the slogan "formal verification proves rules." The aim is to build the machine in your head: Solidity source becomes bytecode, bytecode becomes a simpler program form, the specification becomes another program, the two are combined, that combined program becomes a logical question, and a solver answers the question.

## The Rule We Wanted To Mean

The contract has a natural accounting rule:

```text
totalDeposits == balanceOf(ALICE) + balanceOf(BOB)
```

This is called an invariant. An invariant is a fact that should remain true whenever the contract is observed at stable points. "Stable" matters because programs do work step by step. During the middle of a function, the contract may briefly be between two updates. But before and after public calls, this accounting fact should be true.

Certora users write these rules in CVL, the Certora Verification Language. CVL is a small language for describing what a smart contract is supposed to do. It can call contract functions, read return values, make assumptions, and assert facts.

Here is a small CVL specification for `MiniVault`.

This snippet is simplified for teaching. It uses normal CVL structure and syntax, but the surrounding file paths and config are examples rather than a ready-to-run package.

```cvl
methods {
    function totalDeposits() external returns (uint256) envfree;
    function balanceOf(address) external returns (uint256) envfree;
    function ALICE() external returns (address) envfree;
    function BOB() external returns (address) envfree;
}

invariant total_matches_named_balances()
    totalDeposits() == balanceOf(ALICE()) + balanceOf(BOB());

rule transfer_does_not_create_or_destroy_deposits(address from, address to, uint256 amount) {
    env e;

    require from == ALICE() || from == BOB();
    require to == ALICE() || to == BOB();
    require e.msg.sender == from;

    uint256 totalBefore = totalDeposits();

    transferCredit(e, to, amount);

    uint256 totalAfter = totalDeposits();

    assert totalAfter == totalBefore,
        "internal credit transfers must not change totalDeposits";
}
```

There are three things to notice.

First, the `methods` block tells CVL about contract functions we want to read directly. Some functions are marked `envfree`. In CVL, an `env` value represents the blockchain call environment: the sender, call value, block timestamp, and other context that exists when a transaction calls a contract. A function marked `envfree` can be read without passing that environment. `balanceOf`, `totalDeposits`, `ALICE`, and `BOB` are getter-like reads, so the spec treats them as environment-free. State-changing public functions such as `transferCredit` are known from the compiled contract and can still be called from the rule.

Second, the invariant says the accounting total should match Alice plus Bob. The Prover can turn an invariant into checks around many possible contract actions.

Third, the explicit rule says something narrower: `transferCredit` should not create or destroy deposits. This rule is useful for teaching because the bug is right there. The function transfers internal credit but increments `totalDeposits`.

For example, the Prover can find a path like this:

```text
1. Start with empty storage.
2. Alice deposits 10.
3. Alice calls transferCredit(BOB, 4).
4. The contract subtracts 4 from Alice.
5. The contract adds 4 to Bob.
6. The contract incorrectly adds 4 to totalDeposits.
7. The rule checks totalAfter == totalBefore.
8. The rule fails.
```

This looks like a test case. The difference is that we did not write "deposit 10, transfer 4" as a test case. We wrote a rule. The Prover searched the symbolic space of possible values and found numbers that break the rule.

Symbolic means "represented by a name whose value is not fixed yet." Instead of choosing `amount = 4` at the beginning like a normal test, the Prover treats `amount` as an unknown number and asks which values could make the rule fail.

## A Tiny Config File

A normal run is driven by a command and often a config file. A config file is just a file that lists inputs and options.

A teaching version might look like this:

```json
{
  "files": ["MiniVault.sol"],
  "verify": "MiniVault:MiniVault.spec",
  "solc": "solc8.20",
  "msg": "MiniVault accounting example"
}
```

This file is written as JSON, JavaScript Object Notation. JSON is a common text format for structured data: lists, strings, numbers, booleans, and key-value fields.

The command might look like this:

```bash
certoraRun MiniVault.conf
```

You do not need to install or run anything for this article. In this workspace, however, there is a local toolchain under `.local-prover/`, so I also ran a temporary version of the example to capture real output. The local toolchain contains `emv.jar`, `certoraRun.py`, a Python virtual environment, JDK 19, Z3, CVC5, and `solc7.6`. JDK means Java Development Kit, the package needed to run and build Java-family programs. Z3 and CVC5 are solver programs.

The article's main Solidity snippet uses Solidity 0.8.20. The local toolchain only had Solidity 0.7.6 available, so the temporary run used the same `MiniVault` bug with manual overflow checks added to mimic the overflow checks Solidity 0.8 inserts automatically. The accounting bug is unchanged: `transferCredit` still increments `totalDeposits`.

With the local environment wired in, the run command had this shape:

```bash
.local-prover/venvs/certora-prover/bin/python \
  .local-prover/certora/certoraRun.py MiniVault.conf \
  --jar .local-prover/certora/emv.jar \
  --short_output
```

The run printed this useful core output:

```text
The scene contains 1 contracts:
MiniVault : 0xce4604a0000000000000000000000001
Running initial transformations
Has CVL checks.
Checking CVL MiniVault.spec for contract MiniVault
Unrolling loops 1 time, unwinding condition is asserted
Verified: total_matches_named_balances-Using general requirements-withdraw(uint256)
Verified: total_matches_named_balances-Using general requirements-deposit()
Verified: total_matches_named_balances-Induction base: After the constructor
Violated: transfer_does_not_create_or_destroy_deposits
Violated: total_matches_named_balances-Using general requirements-transferCredit(address,uint256)
```

That is already a compact story:

```text
The constructor starts in a good state.
deposit preserves the accounting invariant.
withdraw preserves the accounting invariant.
transferCredit breaks the accounting invariant.
The explicit transfer rule also fails.
```

The generated `Reports/output.json` summarized the same result:

```json
{
  "rules": {
    "envfreeFuncsStaticCheck": {
      "SUCCESS": [
        "ALICE()",
        "BOB()",
        "balanceOf(address)",
        "totalDeposits()"
      ]
    },
    "total_matches_named_balances": {
      "Induction base: After the constructor": "SUCCESS",
      "Induction step: after external (non-view) methods": {
        "Using general requirements": {
          "FAIL": [
            "transferCredit(address,uint256)"
          ],
          "SUCCESS": [
            "deposit()",
            "withdraw(uint256)"
          ]
        }
      }
    },
    "transfer_does_not_create_or_destroy_deposits": "FAIL"
  }
}
```

The call-trace text for the explicit transfer rule showed the failing execution in internal detail. Here is a shortened excerpt from `Reports/ctpp_transfer_does_not_create_or_destroy_deposits.txt`:

```text
[LabelInstance] totalBefore = MiniVault.totalDeposits()
    [Load] Load from MiniVault.totalDeposits -> 0

[LabelInstance] MiniVault.transferCredit(e, to, amount)
    [Load]  Load from MiniVault.balances[0xb0b] -> ...
    [Load]  Load from MiniVault.balances[0xa11ce] -> 17025
    [Store] Store at MiniVault.balances[0xb0b] -> ...
    [Store] Store at MiniVault.balances[0xa11ce] -> 17040
    [Load]  Load from MiniVault.totalDeposits -> 0
    [Store] Store at MiniVault.totalDeposits -> 15

[LabelInstance] totalAfter = MiniVault.totalDeposits()
    [Load] Load from MiniVault.totalDeposits -> 15

[LabelInstance] assert totalAfter == totalBefore
```

The same file also printed CVL model values:

```text
cvl.display : from          -> 0xb0b
cvl.display : to            -> 0xa11ce
cvl.display : amount        -> 0xf
cvl.display : e.msg.sender  -> 0xb0b
cvl.display : totalBefore   -> 0x0
cvl.display : totalAfter    -> 0xf
```

Those numbers are not a hand-written test. They are values the solver found. Translated into normal language:

```text
Bob transfers 15 internal credits to Alice.
totalDeposits starts at 0.
transferCredit incorrectly stores totalDeposits = 15.
The assertion totalAfter == totalBefore fails.
```

The local run exited nonzero because the rule really failed, and because this local install also tried optional solver commands that were not installed before timing out on background cleanup. The important artifacts were still produced: the rule-status JSON and the call trace.

The important point is that the user gives Certora two worlds:

```text
Contract world: MiniVault.sol
Rule world:     MiniVault.spec
```

Certora's job is to compile both worlds into one checkable problem.

## Map Of The Machine

Here is the pipeline at a high level.

```mermaid
flowchart TD
    A["User input: Solidity, CVL, config"] --> B["certoraRun.py builds context"]
    B --> C["certoraBuild.py writes build and verify JSON"]
    C --> D["EntryPoint.kt selects verification flow"]
    D --> E["SceneFactory builds CVL scene"]
    E --> F["CVL builder and type checker parse and check CVL"]
    D --> G["SceneFactory builds prover scene"]
    G --> H["Disassembler reads Ethereum Virtual Machine bytecode"]
    H --> I["Decompiler recovers method Three Address Code"]
    I --> J["ContractClass wraps Three Address Code methods and storage"]
    F --> K["CVLCompiler lowers rules to Three Address Code"]
    J --> L["CVLInvocationCompiler inlines contract calls"]
    K --> L
    L --> M["RuleChecker and CompiledRule prepare checkable rules"]
    M --> N["Verifier simplifies and splits"]
    N --> O["LeinoWP builds the solver question"]
    O --> P["Solver checker emits solver logic and runs solvers"]
    P --> Q["RuleCheckResult and call trace report result"]
```

We will walk through this diagram slowly.

Before that, here are the core words.

EVM means Ethereum Virtual Machine. It is the low-level machine that runs Ethereum smart contracts. Solidity is not what the chain executes directly. Solidity is compiled into EVM bytecode, which is a compact list of low-level instructions.

ABI means Application Binary Interface. It describes how to call compiled contract functions: function names, argument types, return types, and how values are encoded into bytes. If bytecode is the machine's instruction tape, the ABI is the calling manual.

CVL means Certora Verification Language. It is Certora's language for writing rules about contracts.

TAC means Three Address Code. In this codebase, TAC is Certora's simpler internal program form. It breaks complicated operations into small commands over named variables. That makes later analysis easier than working directly with EVM stack instructions.

SMT means Satisfiability Modulo Theories. It is a family of solver technology for questions like "is there any assignment of values that makes these formulas true?" The "theories" part means the solver understands built-in domains such as integers, bit-vectors, arrays, and Boolean logic.

VC means verification condition. A verification condition is the logical question generated from the program and the rule. For our example, it is a precise version of "is there a possible execution that breaks the accounting rule?"

SSA means Static Single Assignment. In SSA-like form, each variable name is assigned once. Instead of changing `x` many times, the program uses names like `x_1`, `x_2`, and `x_3`. This makes data flow easier to reason about.

SAT means satisfiable. The solver found values that make the logical question true. In Certora's usual rule-checking shape, SAT means the solver found a possible counterexample.

UNSAT means unsatisfiable. The solver could not find any values that make the bad condition possible, for the encoded model and chosen configuration. In Certora's usual rule-checking shape, UNSAT is the successful result.

Now we can descend one layer at a time.

## Stage 1: The Python Front Door

User-facing view:

```bash
certoraRun MiniVault.conf
```

What the user sees is a single command. The command points to files, a contract, a spec, and options.

What the Prover does internally starts in Python. The source file is:

```text
CertoraProver/scripts/certoraRun.py
```

The important function is `run_certora()`. It builds a context from the command-line arguments and config file, gathers metadata, runs the build step, and then chooses whether to run locally or remotely.

Context here means "the collected settings for this run." It includes things like which Solidity files to compile, which contract is primary, which spec file to use, and which options are enabled.

The Python code then calls the build machinery in:

```text
CertoraProver/scripts/CertoraProver/certoraBuild.py
```

The important function is `build(context)`.

That build step creates internal JSON files. These structured files are used here as a handoff format between the Python build layer and the Kotlin prover layer.

The two key files are:

```text
.certora_build.json
.certora_verify.json
```

The source code in `certoraBuild.py` writes these files during the build. The helper names in `CertoraProver/scripts/Shared/certoraUtils.py` also expose those file names.

For `MiniVault`, you can think of `.certora_build.json` as containing the compiled contract material:

```text
MiniVault source file
MiniVault ABI
MiniVault runtime bytecode
MiniVault constructor bytecode
source maps
storage layout
method information
```

And `.certora_verify.json` as containing verification material:

```text
which contract to verify
which spec to use
which rules are selected
which options are enabled
```

Source maps deserve a quick definition. A source map connects compiled code back to source code locations. If instruction 283 in the bytecode came from `balances[to] += amount`, the source map is how a later report can point back to the Solidity line instead of only showing bytecode.

Storage layout means the compiler's description of where state variables live in contract storage. `totalDeposits` and `balances` do not live in ordinary memory. They live in persistent contract storage. The Prover needs the storage layout so it can understand which low-level storage reads and writes correspond to which Solidity variables.

So after stage 1, Certora has not yet "proved" anything. It has built the package of facts that later stages will consume.

For `MiniVault`, the first important handoff is:

```text
Solidity source + CVL spec + config
    -> certoraRun.py
    -> certoraBuild.py
    -> .certora_build.json + .certora_verify.json
```

## Stage 2: Kotlin Entry Point Chooses The Flow

The prover implementation is mostly Kotlin. Kotlin is a programming language that runs on the Java Virtual Machine, which is the runtime used by Java and many Java-family languages.

The source file that picks the verification flow is:

```text
CertoraProver/src/main/kotlin/EntryPoint.kt
```

The file loads the build and verification JSON files. In the Certora-script flow, it constructs:

```kotlin
CertoraBuilderContractSource(...)
CertoraBuilderSpecSource(...)
```

and then calls:

```kotlin
IntegrativeChecker.run(specSource, contractSource)
```

The name `IntegrativeChecker` is useful. This is the stage where the contract world and the spec world start to be integrated. The Prover does not check Solidity alone. It does not check CVL alone. It checks the combined program: "run this contract behavior inside this rule and see whether the assertion can fail."

The relevant source file is:

```text
CertoraProver/src/main/kotlin/verifier/IntegrativeChecker.kt
```

The key function is:

```kotlin
suspend fun run(specSource: ISpecSource, contractSource: IContractSource)
```

The function does two scene-building passes:

```kotlin
val cvlScene = SceneFactory.getCVLScene(contractSource)
var query = specSource.getQuery(contractSource.instances(), cvlScene)
val scene = SceneFactory.getScene(contractSource, SceneType.PROVER, cvl)
```

A scene is Certora's model of the contracts being verified. Think of it as a workspace object that contains contract instances, methods, bytecode-derived programs, storage information, and later the spec.

There are two scenes because CVL needs some contract information before the full prover scene is built. For example, when the CVL parser sees `balanceOf(address)`, it needs to know what methods exist and what their types are. But full method TAC loading is heavier, so Certora first builds a lighter CVL scene.

For `MiniVault`, the first scene answers questions like:

```text
Does MiniVault have a function named balanceOf?
What type does balanceOf return?
Does MiniVault have transferCredit(address,uint256)?
What is the primary contract?
```

The full prover scene later answers deeper questions:

```text
What does transferCredit actually do at bytecode level?
Which storage slots does it read and write?
How do we inline its behavior into a CVL rule?
```

This split is a good example of how real tools are built. They rarely have one giant "verify" function. They pass progressively richer models through many layers.

## Stage 3: Contract Sources Become A Scene

The source files for this stage are:

```text
CertoraProver/src/main/kotlin/scene/SceneFactory.kt
CertoraProver/src/main/kotlin/scene/source/CertoraBuilderContractSource.kt
CertoraProver/src/main/kotlin/scene/loader/StandardProverContractLoader.kt
CertoraProver/src/main/kotlin/scene/loader/SimpleProverContractLoader.kt
CertoraProver/src/main/kotlin/verifier/ContractUtils.kt
```

`CertoraBuilderContractSource` reads the build configuration. It exposes contract instances to the scene. A contract instance is one compiled contract plus its build metadata: bytecode, ABI, storage layout, source map information, and links to other contracts if any exist.

`SceneFactory.getScene(...)` decides which kind of scene to build. It may wrap the scene in cache-aware layers, but the important user-level idea is simple:

```text
compiled contracts -> scene
```

The scene does not just store raw bytecode. The prover needs a more convenient form, so the loader eventually reaches:

```kotlin
ContractUtils.getContractClassFromInstance(...)
```

That function does three major things:

```text
1. Disassemble runtime bytecode.
2. Disassemble constructor bytecode.
3. Decompile the disassembled EVM into TAC programs.
```

Runtime bytecode is the code that remains on-chain after deployment. Constructor bytecode is the code that runs during deployment to initialize the contract and produce the runtime bytecode. `MiniVault` has constants and storage declarations, so constructor handling still matters even if the example's constructor is implicit.

The result is a `ContractClass`. This is Certora's richer representation of the contract. It contains the decompiled methods, storage layout, transient storage layout if present, disassembled bytecode, constructor code, and contract metadata.

For `MiniVault`, this means the Prover is building an object that says:

```text
ContractClass: MiniVault
  methods:
    deposit()
    withdraw(uint256)
    transferCredit(address,uint256)
    balanceOf(address)
    ALICE()
    BOB()
    totalDeposits()
  storage:
    balances
    totalDeposits
  bytecode:
    runtime and constructor instructions
```

That is the contract half of the machine.

## Stage 4: Solidity Becomes EVM Bytecode

Solidity is a source language. The EVM does not run Solidity directly. The Solidity compiler turns the contract into EVM bytecode.

The EVM is stack-based. A stack is a last-in, first-out pile of values. If you push 3, then push 4, then add, the machine pops 4 and 3 and pushes 7.

A high-level Solidity line like this:

```solidity
balances[to] += amount;
```

turns into many low-level actions. At a conceptual level, the EVM has to do this:

```text
compute the storage slot for balances[to]
load the old value from that slot
add amount
check overflow rules inserted by Solidity 0.8
store the new value back to the slot
```

The actual bytecode is compact and not friendly to humans. A teaching-level opcode sketch might look like this:

```text
Conceptual opcode sketch, not exact compiler output:

source                  action
----------------------  ----------------------------------------------
balances[to]            compute mapping slot hash(to, balances.slot)
balances[to]            SLOAD old balance from that slot
+= amount               ADD old balance and amount
Solidity 0.8 check      REVERT if overflow happened
balances[to] = result   SSTORE new balance into that slot
```

`SLOAD` means "storage load." It reads persistent contract storage. `SSTORE` means "storage store." It writes persistent contract storage.

The ABI is also produced around this stage. The ABI tells tools how to call functions. For example, it says `transferCredit` takes an `address` and a `uint256`. It also lets the Prover connect CVL declarations like:

```cvl
function transferCredit(address,uint256) external;
```

to the actual compiled method.

The Prover also consumes source maps and storage layout. Those do not change the contract's behavior. They help the tool understand and explain the behavior.

Without source maps, a counterexample might say:

```text
assert failed after program counter 812
```

With source maps and later report reconstruction, it can point toward:

```text
transferCredit increased totalDeposits
```

This distinction is not cosmetic. A solver can find a mathematical failure in a sea of internal variables. A verification tool has to translate that failure back into language a developer can act on.

## Stage 5: Disassembler Turns Bytes Into Instructions

The disassembler source file is:

```text
CertoraProver/src/main/kotlin/decompiler/Disassembler.kt
```

The relevant functions include:

```kotlin
disassembleRuntimeBytecode(instance)
disassembleConstructorBytecode(instance)
disassemble(...)
bytelistToEVMAssembly(...)
```

Disassembly means turning raw bytes into instruction names and instruction metadata.

For example, raw bytecode might contain bytes that mean:

```text
PUSH1 0x00
SLOAD
PUSH1 0x20
ADD
SSTORE
```

The disassembler walks byte by byte and creates EVM instruction objects. It handles instruction families like `PUSH`, `DUP`, `SWAP`, and `LOG`. It also attaches metadata such as source map information and variable mapping information when available.

This stage is still low level. It has not recovered "the transferCredit function" as a nice high-level function body. It has a stream of EVM instructions.

A simple mental model:

```text
Before disassembly:
    6080604052348015600e...

After disassembly:
    PC  opcode   operand   source hint
    00  PUSH1    0x80      compiler setup
    02  PUSH1    0x40      compiler setup
    ...
    ??  SLOAD             balances[to]
    ??  ADD               balances[to] += amount
    ??  SSTORE            balances[to] += amount
```

PC means program counter. It is the instruction's position in the bytecode.

The real disassembler also has to deal with EVM-specific details such as metadata at the end of bytecode and immutable variables. Immutable variables are values fixed at deployment time and then treated like constants in runtime code.

For `MiniVault`, disassembly gives Certora a precise instruction-level representation of the compiled contract. But instruction-level code is still awkward because EVM code is stack-based and has jumps. The next stage makes it easier to reason about.

## Stage 6: Decompiler Recovers Method-Like Programs

The decompiler source file is:

```text
CertoraProver/src/main/kotlin/decompiler/Decompiler.kt
```

The central function is:

```kotlin
decompileEVM(bytecode, instance)
```

Decompilation here does not mean "turn bytecode back into pretty Solidity." It means "turn bytecode into Certora's internal program form."

The decompiler has to solve an immediate problem: one EVM bytecode blob contains many public functions. Solidity compiles public and external functions into a dispatcher.

A dispatcher is a small piece of code at the beginning of the contract that looks at the first four bytes of call data and jumps to the right function body. Call data is the byte array passed into a contract call. The first four bytes are usually the function selector, a compact identifier derived from the function signature.

For example:

```text
transferCredit(address,uint256)
    -> function selector
    -> dispatcher branch
    -> transferCredit body
```

`Decompiler.kt` uses `DispatchAnalysis` to split dispatcher paths into method-like chunks. That is how Certora gets separate TAC programs for `deposit`, `withdraw`, `transferCredit`, and fallback behavior.

The comments in `Decompiler.kt` also reveal a key implementation detail: the EVM stack is modeled explicitly. The decompiler tracks stack slots, values, and inferred Boolean facts while converting the stack machine into a more ordinary command language.

This is where the jump from "EVM machine" to "program a verifier can work with" really starts.

For `transferCredit`, the decompiler is trying to recover a method-shaped body like:

```text
load msg.sender
check msg.sender is ALICE or BOB
load argument to
check to is ALICE or BOB
load argument amount
read balances[msg.sender]
check enough balance
write balances[msg.sender] - amount
write balances[to] + amount
write totalDeposits + amount
return
```

That is not Solidity source. It is still lower-level. But it is much closer to the structure the rule compiler needs.

The output of this stage includes `EVMTACProgram` values. `EVMTACProgram` is a TAC program still tied closely to EVM-level details. It will be simplified further.

## Stage 7: TAC Makes The Program Less Weird

TAC, Three Address Code, is a simpler program representation. The phrase "three address" comes from compiler design. A command often has a shape like:

```text
x = y + z
```

There is one destination (`x`) and a small number of source values (`y` and `z`). Real Certora TAC is richer than this, but this tiny shape gives the right intuition.

Why does this help?

Because the EVM is awkward for logic. It uses a stack. It stores memory as byte-addressed arrays. It jumps around. It has special opcodes. A verifier wants a program where data flow is visible:

```text
oldBalance = storage[slot]
newBalance = oldBalance + amount
storage[slot] = newBalance
```

That is much easier to translate into logic than a pile of stack pushes and pops.

The source file that coordinates much of the bytecode-to-TAC simplification is:

```text
CertoraProver/src/main/kotlin/verifier/ContractUtils.kt
```

Important functions and classes include:

```kotlin
getContractClassFromInstance(...)
SimplifiedDecompiledContract(...)
simplify(...)
transformEVMToSimple(...)
```

`ContractUtils.simplify(...)` applies a long chain of transformations. A transformation is a pass over the program that rewrites it into a better form while preserving the behavior that matters for verification.

Some of the transformation names in the source are:

```text
DECOMPILER_CLEANUP
FREE_POINTER_PROPAGATION
FREE_MEM_POINTER_SCALARIZE
SOURCE_FINDER_ANNOTATOR
SAFE_CASTING_ANNOTATOR
UNCHECKED_OVERFLOW_ANNOTATOR
ENV_START_BLOCK
DSA
TYPE
SIMPLE_HASH
UNOPTIMIZE_HASHES
TYPE_PEEPHOLE
ANNOTATION_REMOVER
```

You do not need to memorize these. The useful idea is that Certora is doing compiler work before it does solver work.

For `MiniVault`, a conceptual TAC-like sketch for the good part of `transferCredit` might be:

```text
Conceptual TAC sketch, not exact Certora dump syntax:

sender = env.msg.sender
require(sender == ALICE || sender == BOB)

require(to == ALICE || to == BOB)

fromSlot = hash(sender, balances.slot)
fromOld  = storage[fromSlot]
require(fromOld >= amount)

fromNew = fromOld - amount
storage[fromSlot] = fromNew

toSlot = hash(to, balances.slot)
toOld  = storage[toSlot]
toNew  = toOld + amount
storage[toSlot] = toNew
```

And then the bad part:

```text
totalSlot = totalDeposits.slot
totalOld  = storage[totalSlot]
totalNew  = totalOld + amount
storage[totalSlot] = totalNew
```

The source code does not literally use these variable names. But this is the shape of the meaning that later stages need.

One pass name is especially worth defining: DSA. In this codebase, DSA is related to turning assignments into a form where names can be reasoned about more cleanly, similar in spirit to SSA. SSA, Static Single Assignment, means each variable version is assigned once. This helps the solver because the value of a name does not keep changing over time.

For example, instead of:

```text
total = total + amount
total = total + fee
```

an SSA-like form uses:

```text
total_1 = total_0 + amount
total_2 = total_1 + fee
```

Now every value has a clear history.

This is one of the hidden reasons formal verification tools look like compilers inside. Before they ask a mathematical question, they reshape the program into a form where the mathematical question is possible.

## Stage 8: ContractClass Wraps Methods, Constructor, Fallback, And Storage

The source file is:

```text
CertoraProver/src/main/kotlin/scene/ContractClass.kt
```

After disassembly, decompilation, and simplification, Certora needs to present the contract as a collection of methods. `ContractClass` is where those method-level programs become part of the scene.

Important concepts in this file include:

```text
constructor handling
runtime method handling
fallback handling
TACMethod creation
storage layout attachment
method transformations
```

A fallback function is code that runs when no specific function selector matches. Even if a contract does not define a visible fallback, the compiled bytecode may still have fallback behavior, often reverting.

`ContractClass` turns decompiled method code into `TACMethod` objects. A `TACMethod` is Certora's representation of a callable contract method with TAC code attached.

For `MiniVault`, this matters because CVL later says:

```cvl
transferCredit(e, to, amount);
```

That call has to resolve to a `TACMethod` for `transferCredit`. The Prover cannot inline a Solidity function directly. It inlines the TAC method that came from the compiled bytecode.

This is a crucial accuracy point:

```text
Certora does not simply compare CVL to Solidity text.
It verifies against the compiled contract representation.
```

The Solidity text is still important for source maps, storage layout, and user-facing reports. But the executable behavior comes from compiled bytecode that has been disassembled, decompiled, and translated into TAC.

## Stage 9: CVL Is Parsed, Checked, And Enriched

Now switch to the rule side.

The user wrote:

```cvl
rule transfer_does_not_create_or_destroy_deposits(address from, address to, uint256 amount) {
    env e;

    require from == ALICE() || from == BOB();
    require to == ALICE() || to == BOB();
    require e.msg.sender == from;

    uint256 totalBefore = totalDeposits();

    transferCredit(e, to, amount);

    uint256 totalAfter = totalDeposits();

    assert totalAfter == totalBefore,
        "internal credit transfers must not change totalDeposits";
}
```

The first parser entry from the scene layer is in:

```text
CertoraProver/src/main/kotlin/scene/SpecSource.kt
```

`ISpecSource.getCVLQuery()` calls:

```kotlin
CVLTestGenerator.parseCheckCVL(...)
```

That function lives in:

```text
CertoraProver/src/main/kotlin/spec/CVLUtils.kt
```

and it creates a `CVLAstBuilder`.

An AST, Abstract Syntax Tree, is a tree-shaped representation of source code. For example, the expression:

```cvl
totalAfter == totalBefore
```

might become a tree shaped like:

```text
        ==
       /  \
totalAfter totalBefore
```

The AST is easier for a program to inspect than raw text.

The source file for the AST builder is:

```text
CertoraProver/lib/Shared/src/main/kotlin/spec/CVLASTBuilder.kt
```

`CVLAstBuilder.build()` does several important things:

```text
1. Gets the raw CVL AST.
2. Checks imported contract references.
3. Adds current-contract mappings.
4. Collects external and internal functions from compiled contracts.
5. Merges compiler-known functions with CVL method-block declarations.
6. Generates extra rules, including rules derived from invariants.
7. Builds the symbol table and type-annotated AST.
8. Extracts summaries.
9. Calculates method-parameter filters.
10. Returns a CVL object.
```

A symbol table is a map from names to meanings. When the spec says `totalDeposits`, the checker needs to know whether that name is a function, variable, ghost, definition, or unknown name.

Type checking means verifying that expressions make sense by type. For example:

```text
totalDeposits() == balanceOf(ALICE()) + balanceOf(BOB())
```

is type-correct if all three function calls return numbers that can be compared and added.

But this would be nonsense:

```text
totalDeposits() == ALICE()
```

The left side is a number. The right side is an address. A type checker should reject that before any solver is involved.

The CVL type checker source file is:

```text
CertoraProver/lib/Shared/src/main/kotlin/spec/cvlast/typechecker/CVLTypeChecker.kt
```

The class `CVLAstTypeChecker` checks well-formedness and type correctness. Its `typeCheck(...)` method checks methods, rules, invariants, definitions, ghosts, hooks, imported contracts, links, and more.

For invariants, `typeCheckInv(...)` checks invariant parameters, the invariant expression, preserved blocks, and method filters.

For rules, `typeCheckRule(...)` checks parameters, command blocks, and the shape of assertions. The code includes a check that ordinary rules end in an assertion, unless the rule is a generated built-in case.

So before Certora asks the solver anything, it rejects bad specifications as programs.

For `MiniVault`, this stage verifies facts like:

```text
ALICE() returns an address.
balanceOf(address) returns uint256.
totalDeposits() returns uint256.
totalBefore and totalAfter are uint256 values.
transferCredit expects address and uint256 arguments.
The final command is an assert.
```

It also turns the invariant into checkable work. An invariant is compact in the spec, but the Prover needs rules that check when it must hold.

The result of this stage is a `CVL` object. That object is not just parsed text. It contains typed rules, typed invariants, summaries, hooks, method filters, and symbol information.

## Stage 10: Initial Scene Transformations

Back in:

```text
CertoraProver/src/main/kotlin/verifier/IntegrativeChecker.kt
```

the function `runInitialTransformations(...)` prepares the contract scene before the rules are integrated.

This step is easy to skip in a simplified explanation, but it is one of the places where the real tool earns its keep.

The source comments summarize the pass:

```text
Before inline:
  resolve synthetic contract links
  optimize revert strings
  split out memory
  find return buffers that can be converted to return symbols

Resolve calls
Materialize eligible return buffers to return symbols
Inline delegatecalls
Split storage
Run storage analysis
Inline all other calls
Materialize revert management
Unroll
Run TAC optimizations
```

Let's translate that.

Contract linking handles cases where one contract refers to another. `MiniVault` is single-contract, so this is mostly quiet for our example.

Call resolution tries to understand external calls: what contract might be called, what method selector is used, and whether a call can be resolved precisely.

Memory partitioning tries to split one large memory model into more manageable pieces. The EVM has a broad byte-addressed memory area. Solvers do not enjoy giant undifferentiated memory arrays, so the Prover tries to carve memory into simpler regions when it can.

Storage analysis tracks storage access patterns. For `MiniVault`, this means recognizing accesses to `balances` and `totalDeposits`, and attaching useful path information to those reads and writes.

Loop unrolling handles loops by expanding them a bounded number of times. `MiniVault` has no loops, but many contracts do. A bounded expansion means the Prover checks executions up to a chosen loop bound. This is one reason we must say "proved for the encoded model and configuration," not "proved for every possible real-world execution without qualification."

Inlining means replacing a call with the body of what it calls. If function `f` calls function `g`, inlining puts `g`'s code inside `f`'s code at the call site. This makes one larger program that the verifier can analyze directly.

For `MiniVault`, the key point is that by the time CVL calls are compiled, the scene contains contract methods that have already been heavily cleaned up and annotated.

## Stage 11: CVLCompiler Lowers Rules Into TAC

The CVL compiler source file is:

```text
CertoraProver/src/main/kotlin/spec/CVLCompiler.kt
```

The central function for our story is:

```kotlin
compileRule(...)
```

This is where a CVL rule becomes TAC.

The rule:

```cvl
rule transfer_does_not_create_or_destroy_deposits(address from, address to, uint256 amount) {
    env e;

    require from == ALICE() || from == BOB();
    require to == ALICE() || to == BOB();
    require e.msg.sender == from;

    uint256 totalBefore = totalDeposits();

    transferCredit(e, to, amount);

    uint256 totalAfter = totalDeposits();

    assert totalAfter == totalBefore,
        "internal credit transfers must not change totalDeposits";
}
```

becomes a program with setup code, assumptions, calls, and an assertion.

An assumption is a condition the verifier is allowed to rely on. In CVL, `require` means "only consider executions where this condition is true." This is different from Solidity `require`, which is runtime code in the contract. CVL `require` narrows the search space.

An assertion is something that must be true. In CVL, `assert` means "if this can be false, report a failure."

The compiler has a command dispatcher:

```kotlin
compileCommand(...)
```

It handles CVL command forms such as:

```text
declarations
definitions
assume
assert
satisfy
assumeInvariant
if
blocks
havoc
resetStorage
contract function application
return
revert
nop
```

Havoc means "replace with an arbitrary value." If a variable is havoced, the verifier treats it as unknown. This is useful for modeling inputs, nondeterministic effects, or values the rule does not constrain.

`compileRule(...)` also generates setup code. The setup is richer than a beginner might expect. It can initialize contract address variables, set up read tracking, set up nonce behavior, handle `lastStorage`, assume facts about code size, enforce valid contract addresses, handle precompiled addresses, and more depending on configuration and scene.

For our example, the intuitive setup is:

```text
Create symbolic values for:
  from
  to
  amount
  env e

Assume type constraints:
  from is an address
  to is an address
  amount is a uint256
  e has valid environment fields

Connect currentContract to the MiniVault instance.
Prepare storage state.
```

Now look at a conceptual TAC-like lowering of the final assertion:

```text
Conceptual TAC sketch, not exact Certora dump syntax:

assertVar = (totalAfter == totalBefore)
AssertCmd(assertVar, "internal credit transfers must not change totalDeposits")
```

The real code path in `CVLCompiler.kt` has `compileAssertCmd(...)`. It creates a transient Boolean variable, compiles the expression into that variable, and emits:

```kotlin
TACCmd.Simple.AssertCmd(...)
```

Transient here means temporary. The variable exists for the verification program, not as contract storage.

For CVL `require`, the corresponding idea is:

```text
AssumeCmd(from == ALICE || from == BOB)
AssumeCmd(to == ALICE || to == BOB)
AssumeCmd(e.msg.sender == from)
```

So the rule is no longer text. It is becoming a checkable program.

## Stage 12: CVL Calls Inline Contract TAC

The source file for this stage is:

```text
CertoraProver/src/main/kotlin/spec/CVLInvocationCompiler.kt
```

This file explains one of the most important parts of the Prover:

```text
When CVL calls a contract function, Certora inlines the TAC for that function.
```

The relevant functions and classes include:

```kotlin
getMethodForInlining(...)
CodeCallGenerator.generateCode(...)
BasicEnvironmentAdder
ComplexEnvironmentAdder
StackPusher
```

Consider this CVL line:

```cvl
transferCredit(e, to, amount);
```

The spec does not execute Solidity source. It resolves `transferCredit` to the compiled method TAC inside the scene. Then it copies that method body into the rule program with fresh identifiers.

Fresh identifiers matter because the same method might be called more than once. If a rule calls `deposit` twice, the two copies cannot reuse all the same internal variable names as if they were one call. Certora uses call ids to distinguish call instances.

At a teaching level, the inlining looks like this:

```text
Conceptual inlining sketch, not exact Certora dump syntax:

rule transfer_does_not_create_or_destroy_deposits(...) {
    havoc from;
    havoc to;
    havoc amount;
    havoc e;

    assume from == ALICE || from == BOB;
    assume to == ALICE || to == BOB;
    assume e.msg.sender == from;

    totalBefore = call totalDeposits();

    // transferCredit(e, to, amount) is replaced by a copy of
    // MiniVault.transferCredit's TAC body:

    callId = freshCallId();
    msg.sender = e.msg.sender;
    msg.value  = e.msg.value;
    calldata.to = to;
    calldata.amount = amount;
    currentContract = MiniVault.address;

    inline MiniVault.transferCredit TAC with this callId;

    assume call did not revert; // for a normal successful call shape

    totalAfter = call totalDeposits();

    assert totalAfter == totalBefore;
}
```

The real implementation has to handle more cases:

```text
safe calls versus calls that may revert
@withrevert calls
return values
storage snapshots
contract balances
msg.sender
msg.value
tx fields
block fields
call-stack annotations
summaries
```

`BasicEnvironmentAdder` and `ComplexEnvironmentAdder` are especially readable names. They add environment information to the inlined call. For `MiniVault`, the important environment field is:

```text
e.msg.sender
```

because the Solidity modifier checks:

```solidity
require(msg.sender == ALICE || msg.sender == BOB, "unknown user");
```

and the rule sets:

```cvl
require e.msg.sender == from;
```

That is how the CVL variable `from` becomes the caller inside the inlined contract behavior.

The `StackPusher` adds call-stack annotations. These are not needed for the solver's raw mathematical answer, but they are extremely useful for reporting. When a counterexample is found, the report can show a call hierarchy instead of only a flat TAC program.

For `MiniVault`, this is how a report can later say something like:

```text
Rule transfer_does_not_create_or_destroy_deposits
  calls transferCredit(e, BOB, 4)
    reads balances[ALICE]
    writes balances[ALICE]
    writes balances[BOB]
    writes totalDeposits
  assertion fails
```

That human-readable story is built from metadata and annotations added during compilation and inlining.

## Stage 13: The Bug As One Combined Program

At this point, Certora has one combined TAC program.

It contains:

```text
CVL setup code
CVL assumptions
inlined MiniVault method bodies
CVL assertions
metadata for reports
```

The bug path can now be written as a single program story.

First, assume a state where Alice has enough balance:

```text
balances[ALICE] = 10
balances[BOB] = 0
totalDeposits = 10
```

This state might come from an invariant-preservation check after a previous deposit, or from the rule's symbolic setup depending on the specific generated check. The important thing is that the starting state is allowed by the assumptions.

Then inline `transferCredit`:

```text
sender = ALICE
to = BOB
amount = 4

require sender is known user
require to is known receiver
require balances[ALICE] >= 4

balances[ALICE] = 10 - 4 = 6
balances[BOB] = 0 + 4 = 4
totalDeposits = 10 + 4 = 14
```

Then run the assertion:

```text
totalAfter == totalBefore
14 == 10
false
```

Or run the invariant:

```text
totalDeposits == balanceOf(ALICE) + balanceOf(BOB)
14 == 6 + 4
14 == 10
false
```

Everything is now in the same language. The contract behavior and the CVL rule are no longer separate documents. They are one TAC program with an `AssertCmd` that can fail.

This is the heart of the Prover.

## Stage 14: RuleChecker And CompiledRule Prepare The Work

The source files are:

```text
CertoraProver/src/main/kotlin/rules/SpecChecker.kt
CertoraProver/src/main/kotlin/rules/RuleChecker.kt
CertoraProver/src/main/kotlin/rules/CompiledRule.kt
```

`SpecChecker.checkAll()` chooses which CVL rules to check. It respects rule selections from configuration and coordinates rule checking.

`RuleChecker.singleRuleCheck(...)` compiles a single rule and then checks it. It also handles cases such as:

```text
multi-assert rules
sanity checks
parametric rules
static checks
rule skipping
error conversion
```

A multi-assert rule is a rule with more than one assertion. Certora can split such a rule into subrules. This helps reporting and solving. If one rule has three assertions and the second one fails, it is much nicer to report the specific failing assertion.

`CompiledRule.staticRules(...)` constructs a `CVLCompiler`, calls:

```kotlin
compileRule(...)
```

and converts the output into checkable TAC programs.

Before checking, Certora can apply summaries, ghost hooks, and axiom transformations.

A summary is a simplified model of a function. Instead of inlining a large function body, a summary can say what matters about the function. This is useful when exact code is too large or when external code is unknown.

A ghost is specification-only state. It does not exist in the Solidity contract. Users can use ghost state to track abstract facts for verification.

An axiom is a logical fact assumed by the verifier. Axioms are powerful and dangerous: if an axiom is wrong, the tool may prove something for the wrong reason.

For `MiniVault`, we do not need summaries or ghosts. But the same rule-checking machinery handles serious production specs that do.

The important handoff is:

```text
CompiledRule
  rule: transfer_does_not_create_or_destroy_deposits
  tac: combined CVL + contract TAC
```

Then `CompiledRule.check(...)` calls:

```kotlin
TACVerifier.verify(...)
```

Now we are entering the verification engine.

## Stage 15: TACVerifier Simplifies, Converts, And Splits

The source file is:

```text
CertoraProver/src/main/kotlin/verifier/TACVerifier.kt
```

The key functions include:

```kotlin
checkVCOnPresimplified(...)
handlePresolver(...)
leinoVCWithSplitting(...)
verifySingleSmtVc(...)
```

`TACVerifier` receives the combined TAC program for a rule.

It first performs more simplification and normalization. One important function name is:

```kotlin
toSimpleSimpleSSAFoldAndSkeyAnnotate(...)
```

That name is dense, but the broad idea is:

```text
make the TAC simpler
move toward SSA-like form
fold expressions where useful
annotate storage keys
prepare the program for solver translation
```

Storage keys matter because mappings like:

```solidity
balances[user]
```

are not stored as a friendly table in EVM storage. A mapping slot is computed using hashing. The Prover needs to track those keys well enough to understand when two storage accesses refer to the same location.

For our example:

```text
balances[ALICE]
balances[BOB]
totalDeposits
```

must remain distinguishable.

`TACVerifier` also checks whether the program has any assertions at all. If no `AssertCmd` remains, the result can sometimes be determined without calling an SMT solver. For our rule, an assertion definitely remains:

```text
assert totalAfter == totalBefore
```

Then comes splitting.

Splitting means dividing one hard verification problem into smaller subproblems. Real smart contracts have branches:

```text
if caller is Alice ...
if caller is Bob ...
if amount is zero ...
if amount is nonzero ...
if a call reverts ...
if a call succeeds ...
```

One giant logical question can be too hard. Several smaller logical questions can be easier.

`TACVerifier.kt` uses split machinery such as:

```text
SplitTree
PivotSplitter
NonLinearSplitter
DeciderSplitter
CascadingSplitter
```

You do not need the details to understand the concept. The Prover tries to break a large control-flow graph into smaller solver jobs while preserving the meaning of the check.

For `MiniVault`, splitting might separate paths like:

```text
to == ALICE
to == BOB
amount == 0
amount > 0
sender == ALICE
sender == BOB
```

The failing path is one of the simple ones:

```text
sender == ALICE
to == BOB
amount > 0
```

Once a subproblem is ready, `verifySingleSmtVc(...)` calls:

```kotlin
LeinoWP(...).generateVCs()
```

That creates the verification condition.

## Stage 16: Verification Conditions With Ok And Reachability

The source files are:

```text
CertoraProver/src/main/kotlin/vc/gen/LeinoWP.kt
CertoraProver/src/main/kotlin/vc/gen/LExpVC.kt
```

The class name `LeinoWP` refers to a weakest-precondition style verification algorithm associated with K. Rustan M. Leino's work. A weakest precondition is a condition that must be true before running code in order for a desired result to be guaranteed after the code runs.

You do not need to know the full theory to understand the shape used here.

The Prover has a control-flow graph. A control-flow graph is a graph of program blocks and jumps. A block is a straight-line chunk of commands. Edges say which block can run next.

For each block, `LeinoWP` creates logical variables related to:

```text
ok(block)
reachable(block)
```

`reachable(block)` means the execution can reach that block.

`ok(block)` means, roughly, "from this block onward, the assertions are safe under the encoded rules."

The source file `SMTCounterexampleModel.kt` later reads assignments to metadata-marked `LEINO_REACH_VAR` and `LEINO_OK_VAR` variables, which is how a solver model can say which blocks were reached and which block went bad.

`LeinoWP.generateVCs()` builds:

```text
block definitions
startNotOkay
reachability equations
```

`startNotOkay` is especially important. The Prover asks whether the start block can be "not okay."

In teaching form:

```text
Can ok(startBlock) be false?
```

If yes, there is a possible execution that reaches an assertion failure.

If no, no encoded execution reaches an assertion failure.

Here is a tiny conceptual verification condition for our transfer rule:

```text
Conceptual VC sketch, not exact Certora dump syntax:

Definitions:
  reachable(start) = true

  ok(assertBlock) =
      (totalAfter == totalBefore)

  ok(transferBlock) =
      if transferCredit succeeds then ok(assertBlock)

  ok(start) =
      assumptions imply ok(transferBlock)

Question:
  Is not ok(start) possible?
```

Now substitute the bug path:

```text
amount = 4
totalBefore = 10
totalAfter = 14

ok(assertBlock) = (14 == 10) = false
ok(start) = false
not ok(start) = true
```

So the bad condition is possible.

That means the verification condition is satisfiable. In Certora's normal safety-rule interpretation, that becomes a SAT result and a counterexample.

## Stage 17: LExpVC Becomes SMT

The source file for solver-query generation and execution is:

```text
CertoraProver/src/main/kotlin/verifier/LExpVcChecker.kt
```

The logical expression container is:

```text
CertoraProver/src/main/kotlin/vc/gen/LExpVC.kt
```

`LExpVC` stores logical expressions plus metadata. It is still Certora's internal representation. SMT solvers do not consume Kotlin objects. They consume solver-language queries, commonly in a format called SMT-LIB.

SMT-LIB is a standard text language for SMT solvers. A tiny SMT-LIB-style fragment might look like this:

```lisp
; Teaching sketch, not exact Certora output.
(declare-const amount Int)
(declare-const totalBefore Int)
(declare-const totalAfter Int)

(assert (> amount 0))
(assert (= totalBefore 10))
(assert (= totalAfter (+ totalBefore amount)))

; This is the bad condition.
(assert (not (= totalAfter totalBefore)))

(check-sat)
```

The solver can answer:

```text
sat
```

because `amount = 4`, `totalBefore = 10`, and `totalAfter = 14` satisfy those assertions.

Of course, real Certora output is much more complicated. It has bit-vector widths, storage arrays, hashing models, reachability variables, ok variables, path conditions, and many other details.

But the shape is the same:

```text
declare unknowns
assert facts about the program
assert facts about the chosen path
assert the bad condition
ask whether all of this can be true together
```

`LExpVcChecker` has a comment that describes its responsibilities:

```text
configure and execute axiomatization
configure and run SMT checkers
postprocess and interpret solver outputs
```

Axiomatization means adding logical definitions for operations the solver needs to understand in a particular way. For example, a verifier may need axioms for hashing, storage, or certain arithmetic abstractions.

The file also shows that Certora does not simply call one solver once. It can generate executables for solver configurations and run solver races. A solver race means trying multiple solver settings or encodings and accepting the useful result from whichever finishes appropriately first.

The code uses pieces such as:

```text
LExpressionToSmtLib
ExecutableGenerator
raceSolvers
runCoreSolvers
postprocessResult
```

This matters for experienced engineers because it explains a common mystery: two verification jobs with similar rules may behave differently because the solver-facing encoding, split shape, or solver configuration differs. Formal verification is mathematical, but industrial verification is also systems engineering.

## Stage 18: SAT, UNSAT, UNKNOWN, TIMEOUT

Solver results are represented in:

```text
CertoraProver/src/main/kotlin/solver/SolverResult.kt
```

The main results are:

```text
SAT
UNSAT
UNKNOWN
TIMEOUT
SANITY_FAIL
```

For ordinary safety rules:

```text
UNSAT  -> success
SAT    -> failure with counterexample
UNKNOWN -> solver could not determine the answer
TIMEOUT -> solver did not finish in time
```

This can feel backward at first. Why is "unsatisfiable" success?

Because the Prover asks for a bad execution.

The question is not:

```text
Can the rule be true?
```

The question is:

```text
Can the rule be false?
```

For a safe rule, the desired answer is:

```text
No, the bad execution is impossible.
```

That is UNSAT.

For `MiniVault`, the answer is:

```text
Yes, there is a bad execution.
```

That is SAT.

UNKNOWN means the solver did not prove SAT or UNSAT. TIMEOUT means the process ran out of time or resources. These are not proofs of safety. They are "we did not get a definitive answer" results.

SANITY_FAIL is different. It means a sanity check found that the rule itself may be broken or vacuous. A vacuous rule is one that passes for an unhelpful reason, often because its assumptions are impossible.

For example:

```cvl
require amount > 10;
require amount < 5;
assert totalAfter == totalBefore;
```

No `amount` can be both greater than 10 and less than 5. The assertion "passes" because there are no executions left to check. That is not useful verification.

Certora has rule sanity machinery in the `rules/sanity` area and reporting paths that can warn about these situations.

## Stage 19: The Counterexample Model

When the solver returns SAT, it can also return a model.

A model is an assignment of values that makes the logical formulas true. For our bad-condition query, a model might contain:

```text
from = ALICE
to = BOB
amount = 4
totalBefore = 10
totalAfter = 14
reachable(assertBlock) = true
ok(assertBlock) = false
```

The source file for SMT counterexample models is:

```text
CertoraProver/src/main/kotlin/solver/SMTCounterexampleModel.kt
```

`SMTCounterexampleModel` stores TAC assignments, reachable bad block information, missing reachability definitions, consolidated edge blocks, and havoced variables.

In plain language:

```text
It stores the solver's chosen values and enough control-flow information
to reconstruct the failing execution path.
```

The model can answer questions like:

```text
Which blocks were reachable?
Which ok variables were false?
What value did this TAC variable have?
Which variables were arbitrary because of havoc?
```

For `MiniVault`, this is where the mathematical answer becomes a concrete example.

The solver does not care that "Alice" is a friendly name. It cares about bit-vector or integer values representing addresses. Later stages format those values back into readable report data.

That distinction matters:

```text
Solver view:
  address value 0x000...A11CE
  amount value 4
  storage map updated at hashed key K1

Developer view:
  Alice transferred 4 credits to Bob.
  totalDeposits changed from 10 to 14.
```

The report layer bridges those views.

## Stage 20: RuleCheckResult Turns Solver Output Into Results

The result conversion source file is:

```text
CertoraProver/src/main/kotlin/rules/CompiledRule.kt
```

After `TACVerifier.verify(...)` returns, `CompiledRule.CompileRuleCheckResult.toCheckResult(...)` converts the verifier result into a `RuleCheckResult`.

The `RuleCheckResult` data types live in:

```text
CertoraProver/src/main/kotlin/rules/RuleCheckResult.kt
```

There are two broad single-rule result shapes:

```text
Basic
WithCounterExamples
```

A successful UNSAT result usually does not need a counterexample. It can be reported as a basic result with details and report links.

A SAT result needs examples. `CompiledRule.generateSingleResult(...)` creates a `RuleCheckResult.Single.WithCounterExamples` when the verifier returns a failure with examples.

The code path builds:

```text
assertion metadata
call resolution table
counterexample data
local assignments
call trace
HTML report links
alerts
```

HTML means HyperText Markup Language, the document format used by web pages. Certora reports can include HTML artifacts that let users inspect rule results and TAC dumps.

For `MiniVault`, this is the layer that decides the result is not just:

```text
SAT
```

but:

```text
Rule transfer_does_not_create_or_destroy_deposits failed.
Counterexample:
  from = ALICE
  to = BOB
  amount = 4
  totalBefore = 10
  totalAfter = 14
Violated assertion:
  internal credit transfers must not change totalDeposits
```

The exact formatting depends on configuration and report UI, but the data flow is in the source.

## Stage 21: Call Trace Generation Reconstructs The Story

The call trace generator source files include:

```text
CertoraProver/src/main/kotlin/report/calltrace/generator/GenerateCallTrace.kt
CertoraProver/src/main/kotlin/report/calltrace/generator/EVMCallTraceGenerator.kt
CertoraProver/src/main/kotlin/report/calltrace/CallTrace.kt
```

`GenerateCallTrace.kt` explains the idea clearly in its comment: it traverses the control-flow graph of the program in topological order, visits only blocks chosen by the counterexample model, records calls and summaries using a stack, records parameters, return values, and return status, and stops when it reaches the first violated assertion.

Topological order means an order that respects the direction of edges in a graph. If block A must run before block B, A appears earlier in the traversal.

For EVM projects, `generateCallTrace(...)` chooses:

```kotlin
EVMCallTraceGenerator(...)
```

`EVMCallTraceGenerator` handles annotations and snippets. A snippet is metadata attached to TAC commands to help explain what they represent. The file handles storage snippets, balance snippets, transfer snippets, assignment snippets, branch snippets, halt snippets, CVL function snippets, ghost snippets, and assertion snippets.

This is why earlier metadata mattered.

When the decompiler and compiler preserve source locations, call ids, CVL ranges, snippets, and annotations, the report can reconstruct a useful narrative:

```text
Rule starts.
Assume from is Alice or Bob.
Assume to is Alice or Bob.
Call transferCredit.
Inside transferCredit:
  branch: sender is Alice
  branch: receiver is Bob
  storage write: balances[ALICE] changes 10 -> 6
  storage write: balances[BOB] changes 0 -> 4
  storage write: totalDeposits changes 10 -> 14
Return to rule.
Assertion fails.
```

Without that reconstruction, the solver's answer would be technically correct and practically painful. It might just be a list of internal variables:

```text
x_481 = 4
s_92 = 10
s_117 = 14
ok_33 = false
reach_33 = true
```

The engineering challenge is not only finding `ok_33 = false`. It is explaining why a developer should care.

## The Whole MiniVault Failure, End To End

Now we can replay the full path from source code to result.

The user writes Solidity:

```solidity
function transferCredit(address to, uint256 amount) external onlyKnownUser {
    require(to == ALICE || to == BOB, "unknown receiver");
    require(balances[msg.sender] >= amount, "not enough balance");

    balances[msg.sender] -= amount;
    balances[to] += amount;

    totalDeposits += amount;
}
```

The user writes CVL:

```cvl
uint256 totalBefore = totalDeposits();
transferCredit(e, to, amount);
uint256 totalAfter = totalDeposits();
assert totalAfter == totalBefore,
    "internal credit transfers must not change totalDeposits";
```

`certoraRun.py` reads the config and command-line inputs.

`certoraBuild.py` compiles and writes `.certora_build.json` and `.certora_verify.json`.

`EntryPoint.kt` loads those files and calls `IntegrativeChecker.run(...)`.

`SceneFactory` builds a CVL scene so the spec can be parsed and checked against contract information.

`CVLAstBuilder` gets the raw AST, combines compiler-known functions with method declarations, generates invariant-derived rules, builds the symbol table, type-checks, extracts summaries, and calculates method filters.

`SceneFactory` builds the full prover scene.

`ContractUtils.getContractClassFromInstance(...)` disassembles runtime and constructor bytecode, decompiles EVM into TAC, simplifies it, and returns a contract class.

`Disassembler.kt` turns bytes into EVM instructions.

`Decompiler.kt` uses dispatch analysis to split the bytecode into method-like TAC programs.

`ContractClass.kt` wraps those programs into callable `TACMethod` objects with storage and metadata.

`IntegrativeChecker.runInitialTransformations(...)` prepares the scene: call resolution, storage analysis, memory partitioning, loop unrolling, inlining, and optimizations.

`CVLCompiler.compileRule(...)` lowers the CVL rule into TAC: setup, havoced parameters, assumptions, calls, and assertion commands.

`CVLInvocationCompiler.kt` resolves `transferCredit(e, to, amount)` to the compiled method TAC and inlines it into the rule.

`RuleChecker.kt` and `CompiledRule.kt` prepare the rule for checking, splitting assertions if needed and applying spec-related transformations.

`TACVerifier.kt` simplifies the combined TAC, moves it toward SSA-like form, splits hard cases, and calls VC generation.

`LeinoWP.kt` creates `ok` and `reachable` equations and asks whether the start can be not okay.

`LExpVcChecker.kt` emits SMT solver queries, runs solver configurations, and postprocesses the result.

The solver finds a model:

```text
from = ALICE
to = BOB
amount = 4
totalBefore = 10
totalAfter = 14
```

That model makes the bad condition true:

```text
not(totalAfter == totalBefore)
not(14 == 10)
true
```

So the solver returns SAT.

`SMTCounterexampleModel.kt` stores the solver's assignments and reachability information.

`RuleCheckResult.kt`, `CompiledRule.kt`, and the call trace generator turn that model into a user-facing report.

The developer sees a rule failure with a counterexample.

And the bug is exactly the line we suspected:

```solidity
totalDeposits += amount;
```

The fix is:

```solidity
// No totalDeposits update belongs here.
```

or, more directly:

```solidity
function transferCredit(address to, uint256 amount) external onlyKnownUser {
    require(to == ALICE || to == BOB, "unknown receiver");
    require(balances[msg.sender] >= amount, "not enough balance");

    balances[msg.sender] -= amount;
    balances[to] += amount;
}
```

After the fix, the same rule should become UNSAT, assuming the rest of the model and configuration are appropriate:

```text
There is no encoded execution where transferCredit changes totalDeposits.
```

That is the shape of a formal verification win.

## Why This Is Not Just Testing With More Inputs

A test chooses inputs, runs the program, and checks what happened.

For example:

```solidity
function testTransferDoesNotChangeTotal() public {
    depositAsAlice(10);
    transferAsAlice(BOB, 4);
    assertEq(totalDeposits(), 10);
}
```

That is valuable. But it checks one path:

```text
Alice
Bob
10
4
```

Formal verification asks about many paths at once by leaving values symbolic:

```text
from: any allowed address
to: any allowed address
amount: any uint256 satisfying the path conditions
storage: any allowed starting storage
environment: any allowed call environment
```

Then the solver searches for values that break the rule.

This is why the `MiniVault` bug can be found without hand-writing the exact failing numbers. The rule describes what must always hold. The solver finds the numbers that make it fail.

However, this does not mean formal verification magically checks everything about the real world.

It checks the encoded program under the chosen model and configuration. That includes choices about:

```text
which contracts are included
which summaries are used
which loop bound is chosen
which rules are written
which environment assumptions are made
which arithmetic and storage models are used
```

A bad rule can miss a bug. A bad assumption can hide a bug. A timeout is not a proof. A summary can be too weak or too strong. Formal verification is powerful because it is precise, and it is demanding for the same reason.

The Prover is not a replacement for thinking. It is a machine for making your thinking executable.

## What The Experienced Engineer Should Notice

If you already build compilers, static analyzers, symbolic execution engines, or distributed systems, the interesting part is the composition.

Certora is not one idea. It is many ideas arranged into a pipeline:

```text
CLI/config ingestion
compiler artifact management
scene construction
bytecode disassembly
bytecode decompilation
method recovery
internal program normalization
storage analysis
call resolution
spec parsing
spec typechecking
rule generation
rule lowering
method inlining
assertion splitting
verification condition generation
SMT encoding
solver orchestration
counterexample reconstruction
report rendering
```

That list is why "it uses an SMT solver" is not a sufficient explanation.

The solver is the last mathematical engine in a long chain. If the earlier chain loses source locations, the result is hard to debug. If storage analysis is too imprecise, the solver gets a harder problem. If the decompiler emits messy TAC, simplification has more work to do. If the CVL compiler generates bad setup code, the solver answers the wrong question.

Formal verification tools are compiler stacks whose output is not machine code. Their output is a question.

That question has to be shaped carefully enough that a solver can answer it and a human can understand the answer.

## A More Detailed Look At The MiniVault Rule Lowering

Let's zoom in on the explicit transfer rule.

Original CVL:

```cvl
rule transfer_does_not_create_or_destroy_deposits(address from, address to, uint256 amount) {
    env e;

    require from == ALICE() || from == BOB();
    require to == ALICE() || to == BOB();
    require e.msg.sender == from;

    uint256 totalBefore = totalDeposits();

    transferCredit(e, to, amount);

    uint256 totalAfter = totalDeposits();

    assert totalAfter == totalBefore,
        "internal credit transfers must not change totalDeposits";
}
```

Conceptual lowered program:

```text
Conceptual TAC sketch, not exact Certora dump syntax:

// Rule parameters become symbolic.
havoc from
havoc to
havoc amount
havoc e

// Type assumptions.
assume isAddress(from)
assume isAddress(to)
assume 0 <= amount < 2^256

// User assumptions.
assume from == ALICE || from == BOB
assume to == ALICE || to == BOB
assume e.msg.sender == from

// Read total before.
totalBefore = inline totalDeposits()

// Inline transferCredit.
sender = e.msg.sender
assume sender == ALICE || sender == BOB

assume to == ALICE || to == BOB

fromSlot = hash(sender, balances.slot)
fromOld = storage[fromSlot]
assume fromOld >= amount

storage[fromSlot] = fromOld - amount

toSlot = hash(to, balances.slot)
toOld = storage[toSlot]
storage[toSlot] = toOld + amount

totalSlot = totalDeposits.slot
totalOld = storage[totalSlot]
storage[totalSlot] = totalOld + amount

// Read total after.
totalAfter = inline totalDeposits()

// User assertion.
assert totalAfter == totalBefore
```

The important thing is that both CVL `require` and Solidity `require` appear as path constraints, but they come from different sources.

The CVL assumptions come from the rule writer:

```cvl
require from == ALICE() || from == BOB();
```

The Solidity conditions come from the compiled contract:

```solidity
require(balances[msg.sender] >= amount, "not enough balance");
```

For a successful-call path, the verifier considers executions where the Solidity `require` does not revert. For `@withrevert` calls, CVL can reason about reverting behavior explicitly through `lastReverted`.

In our normal call, the successful path includes:

```text
fromOld >= amount
```

That lets the solver choose:

```text
fromOld = 10
amount = 4
```

The assertion failure then follows.

## A More Detailed Look At The Invariant

The invariant:

```cvl
invariant total_matches_named_balances()
    totalDeposits() == balanceOf(ALICE()) + balanceOf(BOB());
```

has a different flavor from the explicit transfer rule.

The explicit rule says:

```text
This one function should not change this one quantity.
```

The invariant says:

```text
This accounting relationship should always hold.
```

To check an invariant, a verifier usually needs to check several things:

```text
Does it hold initially?
If it holds before a relevant method, does it hold after?
Are there preserved blocks or method filters that change how it is checked?
```

`CVLAstBuilder.build()` has a step called `generateAndAddExtraRules(...)`. The plan for invariants is not just to store them as decorative expressions. They are converted into rule work that can be checked.

`CVLTypeChecker.kt` checks invariants through `typeCheckInv(...)`, including their expressions and preserved blocks.

For `MiniVault`, the preservation idea is:

```text
Assume:
  totalDeposits == balanceOf(ALICE) + balanceOf(BOB)

Run:
  transferCredit

Check:
  totalDeposits == balanceOf(ALICE) + balanceOf(BOB)
```

The bad path is:

```text
Before:
  totalDeposits = 10
  Alice = 10
  Bob = 0

After transferCredit(ALICE -> BOB, 4):
  totalDeposits = 14
  Alice = 6
  Bob = 4

Check:
  14 == 6 + 4
  14 == 10
  false
```

The invariant and the explicit rule catch related facts:

```text
The rule catches that transferCredit changes totalDeposits.
The invariant catches that the global accounting relation breaks.
```

In a real audit, you often want both local rules and global invariants. Local rules explain function intent. Global invariants catch cross-function accounting drift.

## Why The Prover Needs Storage Layout And Hashing

The Solidity source says:

```solidity
mapping(address => uint256) private balances;
uint256 public totalDeposits;
```

This looks simple. At EVM level, it is not a friendly object with fields.

Contract storage is a giant key-value store where keys and values are 256-bit words. A 256-bit word is a number-sized chunk of 256 binary digits.

For a normal state variable like:

```solidity
uint256 public totalDeposits;
```

the compiler assigns a storage slot, such as slot 1 in a simple layout.

For a mapping like:

```solidity
mapping(address => uint256) private balances;
```

the value for `balances[user]` is stored at a computed location. Conceptually:

```text
slot = hash(user, balances.slot)
storage[slot] = balance
```

The actual Solidity storage formula uses `keccak256`, a cryptographic hash function. A cryptographic hash function maps input bytes to a fixed-size output in a way that is designed to be hard to reverse and hard to collide accidentally.

The Prover has to reason about these storage locations symbolically.

For `MiniVault`, it needs to know:

```text
balances[ALICE] is not balances[BOB]
balances[ALICE] is not totalDeposits
balances[BOB] is not totalDeposits
```

If it cannot separate those locations, it may either miss facts or produce a much harder solver problem.

This is why storage analysis and storage key annotation show up in the pipeline. They are not implementation trivia. They are part of making the proof question tractable.

## Why The Prover Needs Source Maps

The solver does not know Solidity.

It knows formulas.

A counterexample might be born as:

```text
TAC variable v_219 = 14
TAC variable v_201 = 10
ok variable for block 87 = false
reachability variable for block 87 = true
```

That is enough for the machine. It is not enough for a developer.

Source maps and metadata let Certora connect internal commands back to:

```text
MiniVault.transferCredit
totalDeposits += amount
CVL assertion "internal credit transfers must not change totalDeposits"
```

You can see this concern throughout the implementation:

```text
Disassembler attaches source metadata.
ContractUtils includes SOURCE_FINDER_ANNOTATOR and related annotations.
CVLCompiler attaches CVL ranges and assertion metadata.
CVLInvocationCompiler adds call-stack annotations.
RuleCheckResult computes dump graph links.
EVMCallTraceGenerator consumes snippets and annotations.
```

The report is not an afterthought. It is the final compilation target for humans.

## Why The Solver Is Asked For The Bad Thing

This point is worth repeating because it unlocks the meaning of SAT and UNSAT.

Suppose the property is:

```text
totalAfter == totalBefore
```

The Prover asks:

```text
Can totalAfter != totalBefore?
```

For the buggy contract:

```text
totalBefore = 10
amount = 4
totalAfter = 14
```

Yes:

```text
14 != 10
```

So the bad thing is satisfiable:

```text
SAT
```

For the fixed contract:

```text
totalAfter = totalBefore
```

The Prover asks:

```text
Can totalAfter != totalBefore?
```

If the encoding is precise enough and all assumptions are appropriate, no:

```text
UNSAT
```

This is why successful Certora rule checks commonly show as success even though the underlying solver answer is UNSAT. It is not saying "the rule is unsatisfiable." It is saying "the rule violation is unsatisfiable."

## The Boundary Of The Claim

A good verification result is strong, but it is not mystical.

If Certora reports UNSAT for a rule, the careful statement is:

```text
Under the encoded contract model, chosen configuration, summaries,
assumptions, and bounds, the Prover did not find any possible execution
that violates this rule because the violation query was unsatisfiable.
```

That is a mouthful, but each part matters.

Under the encoded contract model:

```text
The tool checks the model it built from bytecode, metadata, and configuration.
```

Chosen configuration:

```text
Options such as loop bounds and summarization affect the checked problem.
```

Summaries:

```text
A summarized function is checked according to the summary, not necessarily by its full body.
```

Assumptions:

```text
CVL require statements and axioms restrict the search space.
```

Bounds:

```text
Bounded unrolling or other bounded settings can limit what is checked.
```

Unsatisfiable violation query:

```text
The solver could not make the bad condition happen.
```

This careful wording does not make formal verification weak. It makes it engineering.

## What To Take Away

The Certora Prover is easiest to understand as a compiler pipeline whose final output is a logical challenge.

For `MiniVault`, the journey is:

```text
Solidity source
  -> EVM bytecode, ABI, source maps, storage layout
  -> disassembled EVM instructions
  -> decompiled method TAC
  -> simplified contract scene

CVL spec
  -> parsed AST
  -> typed CVL object
  -> generated invariant/rule checks
  -> rule TAC

Contract TAC + rule TAC
  -> one combined checkable program
  -> simplified SSA-like TAC
  -> verification condition
  -> SMT query
  -> SAT/UNSAT/UNKNOWN/TIMEOUT
  -> human report and call trace
```

The beginner version is:

```text
Write what should always be true.
Certora searches for a possible execution where it is false.
If it finds one, you get a counterexample.
If the violation is impossible in the encoded model, the rule succeeds.
```

The engineer version is:

```text
Certora builds a source-aware, storage-aware, bytecode-derived internal program,
lowers CVL into the same IR, inlines calls, generates VCs over control-flow
reachability and assertion safety, emits SMT queries, orchestrates solvers,
and reconstructs counterexamples through metadata-rich TAC.
```

Both versions describe the same machine.

The small bug in `MiniVault` is not an overflow trick. It is an accounting bug across multiple pieces of state. That makes it a good example of why formal verification is valuable: the rule is simpler than the space of executions.

Humans are good at saying:

```text
Internal transfers should not change deposits.
```

Machines are good at grinding through:

```text
all symbolic callers
all symbolic receivers
all symbolic amounts
all storage states allowed by the assumptions
all branches created by Solidity compilation
all solver-visible consequences
```

Formal verification is the agreement between those two strengths. You provide the meaning. The tool checks whether the compiled program can betray it.

## Source Landmarks

These are the main local source files used for the explanation:

```text
CertoraProver/scripts/certoraRun.py
CertoraProver/scripts/CertoraProver/certoraBuild.py
CertoraProver/scripts/Shared/certoraUtils.py
CertoraProver/src/main/kotlin/EntryPoint.kt
CertoraProver/src/main/kotlin/verifier/IntegrativeChecker.kt
CertoraProver/src/main/kotlin/scene/SceneFactory.kt
CertoraProver/src/main/kotlin/scene/SpecSource.kt
CertoraProver/src/main/kotlin/scene/source/CertoraBuilderContractSource.kt
CertoraProver/src/main/kotlin/scene/loader/StandardProverContractLoader.kt
CertoraProver/src/main/kotlin/scene/loader/SimpleProverContractLoader.kt
CertoraProver/src/main/kotlin/verifier/ContractUtils.kt
CertoraProver/src/main/kotlin/decompiler/Disassembler.kt
CertoraProver/src/main/kotlin/decompiler/Decompiler.kt
CertoraProver/src/main/kotlin/scene/ContractClass.kt
CertoraProver/src/main/kotlin/spec/CVLUtils.kt
CertoraProver/lib/Shared/src/main/kotlin/spec/CVLASTBuilder.kt
CertoraProver/lib/Shared/src/main/kotlin/spec/cvlast/typechecker/CVLTypeChecker.kt
CertoraProver/src/main/kotlin/spec/CVLCompiler.kt
CertoraProver/src/main/kotlin/spec/CVLInvocationCompiler.kt
CertoraProver/src/main/kotlin/rules/SpecChecker.kt
CertoraProver/src/main/kotlin/rules/RuleChecker.kt
CertoraProver/src/main/kotlin/rules/CompiledRule.kt
CertoraProver/src/main/kotlin/verifier/TACVerifier.kt
CertoraProver/src/main/kotlin/vc/gen/LeinoWP.kt
CertoraProver/src/main/kotlin/vc/gen/LExpVC.kt
CertoraProver/src/main/kotlin/verifier/LExpVcChecker.kt
CertoraProver/src/main/kotlin/solver/SolverResult.kt
CertoraProver/src/main/kotlin/solver/SMTCounterexampleModel.kt
CertoraProver/src/main/kotlin/rules/RuleCheckResult.kt
CertoraProver/src/main/kotlin/report/calltrace/generator/GenerateCallTrace.kt
CertoraProver/src/main/kotlin/report/calltrace/generator/EVMCallTraceGenerator.kt
```

The example CVL style was cross-checked against local specs such as:

```text
CertoraProver/Public/TestEVM/Counter/Counter.spec
CertoraProver/Public/TestEVM/RuleSanityChecks/ExampleFromDocs/Bank.spec
```

The pseudo-TAC, pseudo-opcode, pseudo-VC, and pseudo-SMT snippets in this article are teaching sketches. They are meant to show the shape of the computation, not exact dump syntax emitted by this repository.
