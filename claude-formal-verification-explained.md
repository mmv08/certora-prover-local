# How a Computer Can *Prove* Your Code Is Correct

### A ground-up tour of formal verification — built around one small, broken vault, and the Certora Prover that exposes it

---

Most software gets one honest sentence of assurance before it ships: *"It
passed the tests."* We run the program on a handful of inputs we thought of,
nothing catches fire, and we deploy. That sentence has carried the entire
software industry. It is also, if you look at it directly, an astonishingly
weak claim. It says nothing about the inputs we *didn't* think of — which, by a
cruel law of the universe, are exactly the inputs that contain the bug.

Now put real money behind that sentence. Put it on a system you can never log
into and patch by hand. Suddenly "it passed the tests" feels less like
assurance and more like a prayer.

This article is about replacing the prayer with a proof. Not a metaphorical
proof — an actual, machine-checked, mathematical proof that a program does the
right thing for **every** input it could ever receive, including the
adversarial ones nobody imagined. The field is called **formal verification**,
and we are going to build it up from nothing, one idea at a time, around a
single small program with a bug hiding in plain sight. The tool doing the
proving will be a real one: the **Certora Prover**.

There is a beautiful obstacle in the way of this whole enterprise — a theorem
that seems to say what we want is *impossible*. We will walk straight into it,
and then walk out the other side. Let us start with the broken program.

---

## 1. A vault that holds people's money

Here is the entire program. Read it slowly; we will dissect every line.

```solidity
// SPDX-License-Identifier: GPL-3.0
pragma solidity ^0.7.0;

contract Vault {
    mapping(address => uint256) public balance;

    // Put money in. Whatever you send is credited to you.
    function deposit() public payable {
        balance[msg.sender] += msg.value;
    }

    // Take money out — but only up to what you have.
    function withdraw(uint256 amount) public {
        require(balance[msg.sender] >= amount, "not enough funds");
        payable(msg.sender).transfer(amount);
        // (something is missing here...)
    }

    function balanceOf(address a) public view returns (uint256) {
        return balance[a];
    }
}
```

It is a digital vault: deposit money, withdraw your own money. It looks
correct. An experienced engineer skimming a code review might wave it through.
By the end of this article we will not *believe* whether it is safe — we will
**know**, with the certainty of a theorem.

> **This article does not hand-wave.** Every source excerpt below is quoted
> verbatim from the open-source Certora Prover, with its real `path:line`. Every
> block labelled *"what the Prover emitted"* is captured output from running
> *this exact vault* through a local build of that Prover — the contract above
> lives at `CertoraProver/Public/TestEVM/ClaudeVaultExample/Vault.sol`, and you
> can reproduce all of it. Concept first, then the source that implements it,
> then the output that proves it ran.

---

## 2. The building blocks (a few words, defined as we meet them)

No blockchain background required. New words get one or two sentences, then we
move on.

A **smart contract** is a program that runs on a blockchain. The only
properties of a blockchain that matter here: it is a computer many strangers
share, it runs your code exactly as written, and — the part that should make
you sweat — once deployed, the code typically **cannot be changed**. There is
no hotfix. The first version is the last version.

The language above is **Solidity**, the dominant language for these contracts.
It reads like a cousin of Java or C++, so you can already parse most of it.

Line by line:

- `mapping(address => uint256) public balance;` — a **mapping** is a key→value
  lookup table. The key is an `address` (a user's account, basically a unique
  ID); the value is a `uint256` (an unsigned 256-bit integer — a non-negative
  whole number, and a *very* large one: it can hold values up to about
  1.2 × 10⁷⁷). `balance` answers "how much does this account have stored here?"

- `deposit()` — `msg.sender` is "whoever called this," `msg.value` is "how much
  money they attached," and `payable` means "this function may receive money."
  The body credits the sender's stored balance by what they sent.

- `withdraw(uint256 amount)` — the way out. Three lines, and the bug lives in
  what *isn't* there. We will return with a magnifying glass.

- `balanceOf(...)` — a read-only (`view`) helper that reports any account's
  stored balance. We will use it to interrogate the vault.

That is the whole vocabulary. A vault, two operations, balances in a table.

---

## 3. The test that passes — and lies

Do what we always do: try it.

1. Alice deposits 10. `balance[Alice]` becomes 10.
2. Alice withdraws 10. The check `balance[Alice] >= 10` holds (10 ≥ 10), and 10
   units are sent back to her.

Ten in, ten out. Green checkmark. In ordinary software this is where the story
ends and the feature ships.

Sit with how thin that evidence actually is. We probed exactly one trajectory
through the program. We will see in a moment how many trajectories we *didn't*
probe, and the number is not going to be reassuring.

---

## 4. The bug — and the shape of the space it hides in

Reread `withdraw`, now as a suspicious detective:

```solidity
function withdraw(uint256 amount) public {
    require(balance[msg.sender] >= amount, "not enough funds");
    payable(msg.sender).transfer(amount);
    // (something is missing here...)
}
```

Two quick definitions. `require(cond, "msg")` is a guard: if `cond` is false,
the call **stops and is completely undone**, as if it never happened. That
"stop and undo" is called a **revert** — remember that word, it does real work
later. And `payable(msg.sender).transfer(amount)` is the line that actually
moves `amount` of real money out of the vault and into the caller's hands.

So `withdraw` checks that you have enough, then pays you. Now the detective's
question: after paying Alice, does the program ever record that her stored
balance went *down*?

It does not. There is no `balance[msg.sender] -= amount;`. The vault hands out
cash and never debits its own ledger. Which means:

1. Alice deposits 10. `balance[Alice] = 10`.
2. Alice withdraws 10. Check `10 >= 10` passes. She gets 10. Recorded balance:
   still **10**.
3. Alice withdraws 10 *again*. Check passes again. She gets another 10.
   Still **10**.
4. Repeat until the vault is drained and everyone else's money is gone.

This is not a typo-level bug. It is a *class* of bug — "state not updated after
an effect" — and our earlier test sailed right past it, because the test
withdrew **once**. The failure needs the *second* call. We didn't think to try
two withdrawals, and so we shipped a vault that prints money.

Here is the part worth feeling in your gut as an engineer. How big is the space
of behaviors we'd need to test to be *sure*? A single `uint256` argument has
2²⁵⁶ possible values — already more than the number of atoms in the observable
universe, by a wide margin. Now allow any caller, any starting balances for
every account, any *sequence* of deposits and withdrawals interleaved in any
order. The space of possible executions isn't large; it is effectively
unbounded. Testing visits a measure-zero sliver of it and extrapolates with
crossed fingers.

We don't need more test cases. We need a different kind of argument
entirely — one that covers the whole space at once without visiting it
point by point. The same way you know "every even number is divisible by 2"
without checking even numbers one at a time.

---

## 5. The impossible-sounding goal (and why it isn't impossible)

State the dream precisely:

> For **every** caller, **every** amount, **every** starting state, **every**
> ordering of calls — after a successful withdrawal, the ledger is exactly
> correct.

A claim about *all* points in an unbounded space. You cannot reach a "for all"
by sampling; you can only reach it by *reasoning*. So: get a machine to do the
reasoning.

And immediately we hit the beautiful obstacle. If you have studied a little
theory you can already feel it coming. **The halting problem** — Alan Turing,
1936 — proves there is no general algorithm that can decide whether an
arbitrary program even *finishes running*. Worse, **Rice's theorem**
generalizes this: *every* non-trivial question about what an arbitrary program
*computes* is **undecidable** — there is no algorithm that answers it correctly
for all programs. "Undecidable" is not "hard" or "slow." It is a mathematical
proof that no such algorithm can exist, ever, on any computer.

"Does this contract always keep its ledger correct?" is exactly such a
question. So a tool that perfectly answers it for *all* programs is impossible.
Full stop. This is not a gap in our cleverness; it is a wall in the universe.

Here is the move that makes the entire field possible, and it is genuinely
elegant: **we do not solve the impossible problem. We change the question into
a nearby one that is decidable, and answer that with total rigor.**

Two changes do it:

1. **Bound the unbounded part.** The undecidability comes from unbounded
   loops and recursion — "this might run forever." If we agree to check
   behavior up to a fixed number of loop iterations, the program's possible
   executions become a *finite* (if enormous) object. We are no longer asking
   "does this ever go wrong over infinite time?" but "does this go wrong within
   these bounds?" — a question that *is* decidable. (This honest asterisk has a
   name, **bounded model checking**, and we will look it square in the eye
   later.)

2. **Speak only in decidable logics.** Mathematicians have mapped out specific
   fragments of logic where the question "can this formula be made true?" is
   *guaranteed* answerable by an algorithm — arithmetic on fixed-size integers,
   operations on arrays, and so on. If we can express "the program violates the
   rule" entirely inside those fragments, a machine can settle it.

The rest of the pipeline is essentially one long, ingenious effort to push a
messy real-world program into that decidable box without lying about what the
program does. Keep this frame in your head; everything below is in service of
it.

---

## 6. The adversary, and the contract of intent

Reframe verification as a game, because it genuinely is one.

You make a universal claim: *for all inputs, the ledger stays correct.* An
adversary gets to pick **everything you didn't pin down** — the caller, the
amounts, the starting balances, the order of operations — specifically trying
to make your claim false. You win only if the adversary, playing perfectly,
*cannot* find a single move that breaks you. "For all inputs P holds" is the
same statement as "there does **not exist** an input where P fails." Verification
hunts for that one counterexample with everything it has; failing to find it —
*provably* failing — is the proof.

But the adversary needs to know what counts as "breaking you." The machine
cannot read your intent. You must write the property down precisely, in a
language built for exactly that. That language is **CVL**, the **Certora
Verification Language**. The Solidity says what the program *does*. The CVL says
what must be *true about it*, no matter what. They are separate on purpose:
code and intent, stated independently, then checked against each other.

Here is the property that nails our bug:

```cvl
methods {
    function balanceOf(address) external returns uint256 envfree;
}

rule withdraw_decreases_balance(uint256 amount) {
    env e;
    mathint balanceBefore = balanceOf(e.msg.sender);
    withdraw(e, amount);                       // a successful withdraw
    mathint balanceAfter  = balanceOf(e.msg.sender);
    assert balanceAfter == balanceBefore - to_mathint(amount),
        "a successful withdraw must reduce your balance by exactly the amount";
}
```

That is the verbatim contents of
`CertoraProver/Public/TestEVM/ClaudeVaultExample/Vault.spec` — the actual file
fed to the Prover later in this article, not a simplification.

Read it the way we read the contract:

- `methods { ... balanceOf(address) ... envfree; }` — declares a contract
  function CVL may call. `envfree` means it doesn't depend on *who* calls or
  *when*; it is a pure read, so CVL can use it freely.

- `rule withdraw_decreases_balance(uint256 amount)` — a **rule** is one
  property to prove. The `(uint256 amount)` is the key to everything: `amount`
  is not a value we chose. It is a **symbolic input** — a single variable that
  simultaneously stands for *every possible* 256-bit value. This is the leap
  past testing. We are not asking about `amount = 10`. We are asking about all
  2²⁵⁶ of them in one stroke, plus we never assumed a starting balance, so the
  adversary picks that too.

- `env e;` — the **environment**: the call's context (caller `e.msg.sender`,
  timestamp, and so on). Declared and left free, it means "any caller, any
  context." The adversary's hand grows.

- `mathint balanceBefore = balanceOf(e.msg.sender);` — snapshot the caller's
  recorded balance before. `mathint` is an unbounded mathematical integer, used
  so this bookkeeping arithmetic is exact and never itself overflows;
  `to_mathint(amount)` lifts the 256-bit `amount` into that same exact world so
  the comparison is honest.

- `withdraw(e, amount);` — call the real contract function. Subtlety worth
  internalizing: a plain call like this instructs the prover to consider only
  the executions where it **succeeds** (does not revert). That is precisely the
  scenario we mean — *successful* withdrawals must be honest.

- `mathint balanceAfter = balanceOf(e.msg.sender);` — snapshot after.

- `assert balanceAfter == balanceBefore - to_mathint(amount), "...";` — the
  **assertion**: the thing that must hold on every surviving execution. If the
  adversary can produce *one* scenario where a successful withdrawal leaves the
  recorded balance anything other than `balanceBefore - amount`, the rule falls.

In English: *for every caller, every context, every amount, and every starting
ledger, a successful withdrawal must debit the ledger by exactly the amount.*
No numbers anywhere. A statement about the entire space.

There is a quiet elegance in how the Prover represents this internally, worth
seeing now because it makes the next section concrete. In the parsed spec, an
`assert` and a `require` are *sibling nodes of the same shape* — the difference
is which way the obligation points:

```kotlin
// CertoraProver/lib/Shared/src/main/kotlin/spec/cvlast/CVLAst.kt:1983
data class Assert(
    override val range: Range,
    val exp: CVLExp,
    val description: String?,
    override val scope: CVLScope,
    val invariantPostCond: Boolean = false
) : Simple(), RuleFinalCommand {
    override fun toPrintString() = "assert $exp"
    ...
}
// ...and a few lines down, CVLAst.kt:2011
sealed class AssumeCmd : Simple() {
    data class Assume(
        override val range: Range,
        val exp: CVLExp,
        ...
    ) : AssumeCmd() {
        override fun toPrintString() = "require $exp"
```

Read that closely: a CVL `require` is literally an `Assume` in the source — an
assumption the solver may take for granted — while `assert` is a proof
obligation it must discharge. Same expression machinery, opposite burden of
proof. That single distinction is the entire engine of specification. The
question now is how a machine drags all of this into the decidable box and
settles it. That is the pipeline.

---

## 7. Under the hood: from a contract to a settled theorem

The Certora Prover is a sequence of transformations, each one moving the
problem closer to that decidable box without distorting what the program
actually means. We will take the stages in order. For each, I will give the
plain version, then the genuinely hard problem underneath it, then the idea
that beats it — because the hard problems are where this stops being a tutorial
and starts being interesting.

### Stage 1 — Solidity becomes EVM bytecode, and why we throw the Solidity away

The Solidity you wrote is for humans. The machine that runs contracts does not
read Solidity. That machine is the **EVM**, the **Ethereum Virtual Machine** —
a simple, simulated computer that every blockchain participant runs in lockstep.
It is deliberately primitive: a few hundred tiny instructions.

Those instructions are **bytecode**: the program rewritten as a long list of
minuscule machine steps — push a number, add the top two values, load from
storage, jump. A **compiler** is a translator from a human language down to a
machine one; Solidity's is called `solc`. Feed it `Vault.sol`, get back the
EVM bytecode.

Plain version: we compile the contract. Now the hard, interesting part.

**The Prover verifies the bytecode, not your source — and that is a deliberate,
load-bearing decision.** Every guarantee you produce rests on a set of things
you are forced to trust: the analysis tool, the math, the model of the machine.
That set has a name in security engineering — the **trusted computing base**,
or **TCB**. The smaller it is, the stronger your guarantee. If you verify
Solidity source, you are silently trusting that `solc` translated your intent
faithfully — and compilers are large, optimizing, fallible programs. Compiler
bugs and optimizer assumptions are a real and storied source of vulnerabilities;
the gap between "what I wrote" and "what actually executes" is exactly where
some of the nastiest exploits live. By verifying the bytecode — the code that
will *truly run* — the Prover evicts the entire Solidity compiler from your
trusted computing base. You no longer have to trust `solc` for the property to
hold. That is not a detail; that is the difference between a proof and a proof
with a footnote that quietly undoes it.

After Stage 1, our `Vault` is a list of tiny EVM instructions, and `solc` is no
longer something we have to believe in. When we actually ran this, the Prover's
own log marks the hand-off — the compiled contract enters as a *scene*:

```
What the Prover emitted (Reports/Results.txt):

  Compiling Vault.sol...
  The scene contains 1 contracts:
  Vault : 0xce4604a0000000000000000000000001
```

From here on, nothing the article claims is theoretical: every stage below is
shown first in the Prover's source, then in what it printed for *this* vault.

### Stage 2 — Bytecode becomes TAC: from a stack machine to algebra

Bytecode is faithful but hostile to reasoning. The EVM is a *stack machine*:
values are juggled on an implicit scratch stack, so what any single instruction
*means* depends on a long, invisible history of pushes and pops. You cannot do
clean mathematics on that.

So the Prover lifts the bytecode into a tidy form. Recovering structured,
analyzable code from low-level machine code is called **decompiling** (or
*lifting*). The target form has a name: **TAC**, **Three Address Code**. Its
defining discipline: every instruction does **at most one operation** and writes
its result into **one variable**. The implicit stack dance becomes explicit
algebra:

```
t1 = balance[sender]
t2 = t1 - amount
balance[sender] = t2
```

This is more than tidiness. Notice that each line *defines* a value that later
lines *use* — the program becomes a system of equations rather than a sequence
of mutations. This is the same insight behind **single-assignment** forms used
in optimizing compilers: when every variable is written once, "what is the
value of `t2`?" has exactly one answer, everywhere, forever. And "a value with
exactly one definition" is precisely what you need to translate a program into
logic, because logic has no notion of "the variable changed later." TAC is the
bridge from *executing* to *reasoning*.

This is not a metaphor; it is the literal data structure. The first lift step
walks the raw bytes and decodes each opcode into a structured command:

```kotlin
// CertoraProver/src/main/kotlin/decompiler/Disassembler.kt:106
private fun bytelistToEVMAssembly(bytes: List<UByte>, ...): List<EVMCommand> {
    var i = 0
    val cmds = mutableListOf<EVMCommand>()
    while (i < bytes.size) {
        val op = bytes[i]
        val instruction = simpleInstructionsByOpcode[op] ?: when(op) {
            in DUP.opcodes  -> DUP(op)
            in SWAP.opcodes -> SWAP(op)
            in PushBase.opcodes -> ... PUSH(op, bytes, i) ...
            else -> REVERT
        }
        cmds.add(EVMCommand(i, instruction, meta))
        i += instruction.bytecodeSize
    }
    return cmds
}
```

And the TAC assignment really is just "one variable, one expression" — the
whole of three-address code in a single data class:

```kotlin
// CertoraProver/src/main/kotlin/vc/data/TACCmd.kt:603
data class AssignExpCmd(
    override val lhs: TACSymbol.Var,
    val rhs: TACExpr,
    override val meta: MetaMap = MetaMap()
) : AssigningCmd() {
    override fun argString(): String = "$lhs $rhs"
```

Here is the *actual* TAC the Prover produced for our `withdraw` rule (the
header of an 8,900-line dump it wrote to
`outputs/PresolverRule-withdraw_decreases_balance.tac`):

```
What the Prover emitted (outputs/…withdraw_decreases_balance.tac):

  TACSymbolTable {
      UserDefined { UninterpSort skey }
      BuiltinFunctions {
          to_skey: …TACBuiltInFunction.Hash.ToSkey
          hash_3_keccak: …Hash.SimpleHashApplication,"hashFamily":{…HashFamily.Keccack}
          safe_math_narrow_bv256: …SafeMathNarrow…"returnSort":{"bits":256}
          add_noofl_256: …NoAddOverflowCheck…
      }
      R12:bv256:0
      R13:bv256:1
      R14:bv256:2
      ...
  }
```

Every conceptual claim from the next section is already visible here as real
output: `skey` (storage keys as an abstract sort), `hash_3_keccak`/`Keccack`
(hashing as a named function), `bv256` (256-bit bit-vectors), `add_noofl_256`
(arithmetic with explicit overflow handling). The machine is not improvising;
it is building exactly the logical world we are about to describe.

The elegant payoff: the CVL rule is lowered into the **same TAC form**. The
program and the property you want to prove now live in one language and can be
fused into a single mathematical object. Code and intent stop being two worlds.

### Stage 3 — Modeling the machine honestly: arrays, hashing, and 256-bit truth

This stage rarely gets explained, and it is the most quietly brilliant part of
the whole enterprise. To reason about the program *as logic*, you must model
the EVM's world *as logical objects* — and you must do it without lying, or
your proof is about a fantasy machine.

Three problems, three ideas:

**Storage is an enormous map.** A contract's persistent storage is, abstractly,
a function from 2²⁵⁶ possible slots to 2²⁵⁶-bit words. You cannot represent
that as a giant array in memory — it is astronomically too big. The escape is
the **theory of arrays**, a decidable logical theory that talks about `read`
and `write` on a map *symbolically*, via two axioms a child could state: if you
write `v` at key `k` then read `k`, you get `v`; if you read a *different* key,
you get whatever was there before. The Prover never materializes storage; it
reasons about it through these axioms. Unbounded state, finite logic. In the
source the two operations are exactly `select` and `store`:

```kotlin
// CertoraProver/src/main/kotlin/smt/solverscript/LExpressionFactory.kt:345
fun select(array: LExpression, index: LExpression, mapSort: Tag, storageKeySort: Tag?) =
    applyExp(TheoryFunctionSymbol.Array.Select(mapSort, storageKeySort), array, index) ...

fun store(array: LExpression, index: LExpression, value: LExpression, ...) =
    applyExp(TheoryFunctionSymbol.Array.Store(mapSort, storageKeySort), array, index, value) ...
```

And in the formula the Prover actually generated for our vault, the balance map
shows up as precisely such a select function — `(declare-fun slct_tacBalance!!10
(Int) Int)` — a symbolic read, never a materialized array.

**Mappings are addressed by hashing.** Where does `balance[k]` actually live in
storage? Solidity computes its slot as `keccak256(k . p)` — the cryptographic
hash of the key glued to the variable's declared slot `p`. You obviously cannot
ask an SMT solver to invert or compute a real Keccak hash. So the Prover models
`keccak256` as an **uninterpreted function**: a function with no definition at
all, about which the solver assumes exactly one thing — *it is injective*
(distinct inputs give distinct outputs, i.e., no two keys collide). That single
assumed property is *all* you need to prove that `balance[Alice]` and
`balance[Bob]` are independent slots, and it sidesteps cryptography entirely.
This is a recurring trick in verification: when something is too complex to
model exactly, replace it with the *weakest* abstraction that still supports the
proof. Model less; assume only what you must.

This is not a simplification I am making for the article — it is exactly what
the code does. The axiom generator literally adds *pointwise inverse functions*
to encode injectivity:

```kotlin
// .../smt/axiomgenerators/fullinstantiation/StorageHashAxiomGeneratorPlainInjectivity.kt:134
/* injectivity and arity disambiguation */
hashExpressionsInVcTransformed.groupBy { it.f.hashFamily }.forEachEntry { (hashFamily, hashApps) ->
    BijectionAxiomHelper.addPointwiseInverseFunctions(
        axiomContainer,
        { i -> AxiomatizedFunctionSymbol.Hash.PointwiseInversePerHashFamily(i, hashFamily) },
        hashApps.map { it.exp }
    )
}
// ...later: axiom  "base(keccak(x)) == keccak(x)"
```

And here is that idea *in the actual SMT formula* the Prover handed to the
solver for our vault — Keccak declared as an undefined function, plus an
inverse that recovers its argument (injectivity, stated as a left inverse):

```
What the Prover emitted (formulas/…withdraw_decreases_balance-QF_UFNIA.smt2):

  (declare-fun keccak_3_int (Int Int Int) Int)
  (declare-fun inverse_1_keccak (Int) Int)
  ...
  (assert (= (inverse_1_keccak (keccak_3_int 64 tacCalldatabufCANON1@2 0))
             tacCalldatabufCANON1@2)) ; pointwise inverse at index 1
```

No cryptography, no hashing implementation — just "there is *some* function, and
it is invertible, therefore distinct keys never collide." That is the whole of
how a prover reasons about `mapping` storage, and you are looking at the literal
line it emitted.

**Arithmetic is 256-bit and wraps.** EVM integers are not the integers. They
are values modulo 2²⁵⁶ — exceed the maximum and they wrap around, the way an
odometer rolls over. The Prover carries this precisely: recall the real TAC
above typed every register as `bv256` and named an `add_noofl_256` builtin —
256-bit width and overflow behaviour are first-class, not rounded off, because
at this level a "rounding error" in the model is a missed exploit. It then
*chooses* a logical theory per query — bitvectors, or integer arithmetic with
explicit modular reduction — and the choice is a real enum in the source:

```kotlin
// CertoraProver/src/main/kotlin/smt/solverscript/SmtTheory.kt:84
enum class ArithmeticOperations { LinearOnly, NonLinear, BitVector, Any }
```

For our vault it picked nonlinear integer arithmetic with uninterpreted
functions — the dumped query announces its own logic on line 4:

```
What the Prover emitted (formulas/…withdraw_decreases_balance-QF_UFNIA.smt2):

  (set-option :produce-models true)
  (set-logic QF_UFNIA)
```

`QF_UFNIA` = Quantifier-Free, Uninterpreted Functions, NonlinearInteger
Arithmetic. Hold onto that word *nonlinear* — it is the honest source of the
"sometimes it times out" caveat in §9, and here it is, chosen automatically,
in real output. (Our contract is Solidity 0.7, which has no automatic overflow
checks; the `require(balance[msg.sender] >= amount)` guard is what makes the
debit safe, and the Prover reasons about that guard exactly rather than trusting
it. Solidity ≥ 0.8 would additionally insert its own checked-arithmetic revert,
which the Prover also models.)

One more honest piece. Our `withdraw` calls *out* of the contract —
`transfer(amount)` hands control to the recipient, which may itself be a
program. What does an unknown external program do? Anything it likes — including
calling **back** into your contract before the first call has finished. That is
**reentrancy**, and modeling it requires conservatism: the Prover treats an
external call as able to do the worst legal thing. Hold that thought; it is
about to matter more than it looks.

After Stage 3, every artifact of a real blockchain machine — persistent
storage, hashed mapping slots, modular 256-bit math, hostile external code —
has an exact logical counterpart. We have a faithful mathematical twin of the
program. Nothing real has been rounded off.

### Stage 4 — Cleaning up, and the asterisk on the word "verified"

The Prover now studies and simplifies the TAC. Learning facts about a program
by inspecting it *without running it* is **static analysis** ("static" = not
running, versus "dynamic" = while running). It can prove some value is always
zero, or that two pointers can never alias, and fold those facts in to shrink
the problem.

Then the load-bearing simplification. Programs **loop**, and a loop that runs
an unknown number of times is precisely the unbounded thing that made our goal
undecidable back in §5. The resolution is **loop unrolling**: replace the loop
with a fixed number of copies of its body, one after another — "do it, maybe
again, maybe again," up to a chosen bound — and the program becomes finite and
expressible in logic. The source even spells out the arithmetic of the bound:

```kotlin
// CertoraProver/src/main/kotlin/decompiler/BMC.kt:56
/**
 * UNROLL_CONST: perform UNROLL_CONST rounds of loop unrolling.
 * meaning the loop head appear UNROLL_CONST+1 times
 */
class BMCRunner(private val UNROLL_CONST : Int, private var code: CoreTACProgram) {
```

```kotlin
// CertoraProver/lib/Shared/src/main/kotlin/config/Config.kt:1241
val LoopUnrollConstant = "Choose number of times to unroll loops".let { desc ->
    object : ConfigType.IntCmdLine(
        1,                                  // <-- the default bound
        ... pythonName = "--loop_iter"
```

The default is **1**. And the Prover told us, in plain English, that it applied
exactly this to our run:

```
What the Prover emitted (Reports/Results.txt):

  Unrolling loops 1 time, unwinding condition is asserted
```

(Our vault has no loops, so this changed nothing here — but on real contracts
that one line is the entire meaning of the word "verified," which is why the
Prover prints it.)

This is the asterisk, and intellectual honesty demands we name it plainly.
Unrolling to a bound of *k* means the Prover proves your property for every
execution that uses the loop **at most *k* times**. A bug that only appears on
iteration *k*+1 is, by construction, outside what was proven. This technique —
verifying up to a finite bound — is **bounded model checking**, and it is a
deliberate trade: we surrendered a sliver of generality to buy *decidability*,
which is the only reason any of this terminates with an answer at all. (Our
vault has no loops, so it passes through untouched — but for real contracts,
"verified" means "verified up to the bound," and a serious engineer always
knows what their bound is.) Foreshadowing the other edge: arithmetic that
multiplies two unknown variables lands in **nonlinear integer arithmetic**,
a theory that is itself *undecidable* — the reason some proofs, later, will
honestly time out rather than lie.

After Stage 4 we hold a finite, fully explicit, faithful logical description of
every path the program can take within the bound, fused with the property.

### Stage 5 — One formula instead of a combinatorial explosion

Now the central act. The Prover converts "does any execution break the rule?"
into a single logical statement: the **verification condition**, engineered so
that

> the formula is satisfiable **if and only if** some execution violates your
> rule.

"Satisfiable" means "there is an assignment of values that makes it true." So:
if the formula can *never* be made true, no execution can break the rule, and
the program is correct over the whole space. If it *can* be made true, that
assignment **is** a bug, served with coordinates.

Here is the hard problem, and it is the one every practitioner respects. A
program with *n* independent branches has up to 2ⁿ distinct paths. Our `Vault`
is tiny; real contracts have hundreds of branches and astronomically many
paths. The naive approach — **symbolic execution**, walking each path with
symbols instead of concrete values and collecting its constraints — drowns in
that exponential. Enumerating paths is a losing game.

The idea that wins is to **never enumerate paths at all**. Instead of one
formula per path, the Prover reasons *backward* from the assertion through the
code, accumulating the conditions under which it could fail, and emits **one
compact formula** for the entire procedure — its size growing roughly with the
size of the *code*, not with the *number of paths*. (Reasoning from a desired
outcome back to the conditions that guarantee it is **weakest-precondition**
reasoning; the specific technique for keeping the result compact instead of
exponential is a known and rather beautiful piece of engineering.)

You do not have to take "known and beautiful" on faith — the source cites the
paper, by name, in the class doc comment, and states the precondition that
makes it work:

```kotlin
// CertoraProver/src/main/kotlin/vc/gen/LeinoWP.kt:54
/**
 * Generates Verification Condition (VC) for [core], following
 * Michael Barnett, K. Rustan M. Leino: Weakest-Precondition of
 * Unstructured Programs. PASTE 2005: 82-87.
 *
 * @param core Program in DSA form
 */
class LeinoWP(...)
```

"DSA form" is *dynamic single assignment* — the one-definition-per-variable
discipline from Stage 2, here named as the literal entry requirement: the
program had to become algebra before this step could turn it into logic. And
the verification condition the algorithm builds is exactly three lists glued
together:

```kotlin
// CertoraProver/src/main/kotlin/vc/gen/LExpVC.kt:85
class LeinoLExpVC(
    blockDefinitions: List<LExpression>,
    startNotOkay: List<LExpression>,
    reachability: List<LExpression>,
    ...
) : LExpVC {
    override val lExpressions = (blockDefinitions + startNotOkay + reachability)...
}
```

That middle list, `startNotOkay`, is the adversary from §6 made mechanical:
*assume the program is **not** OK and see if that is satisfiable.* It appears in
the formula the Prover dumped for our vault as a single, blunt line:

```
What the Prover emitted (formulas/…withdraw_decreases_balance-QF_UFNIA.smt2):

  (assert (not OK_0_0_0_0_0_0))
```

The entire question "is the vault correct?" has become "can `not OK` be made
true?" — one line, handed to a solver.

The exponential did not vanish — conservation of difficulty is real. It was
*relocated*, deliberately, into the one place we have spent fifty years
building world-class machinery to fight it: the SAT/SMT solver.

### Stage 6 — Inside the solver: a proof engine, not a guesser

The verification condition goes to an **SMT solver**. SMT is **Satisfiability
Modulo Theories**. Decompose that: at the core is the **SAT problem** —
"satisfiability," can a Boolean formula be made true? "Modulo theories" means
"extended with reasoning about" the decidable theories we built our model
from — bit-vectors, arrays, arithmetic. An SMT solver takes a formula over
exactly those and returns one of two verdicts:

- **SAT** — it found concrete values making the formula true, and it can hand
  them to you.
- **UNSAT** — it has **proven** that *no* values, anywhere, can ever make it
  true.

Internalize how strong UNSAT is. It is not "searched a long while, found
nothing." It is a deductive impossibility result, the same species of fact as
"there is no largest prime." Modern solvers can even emit a **proof
certificate** — an independently checkable artifact witnessing the
impossibility. Symmetrically, SAT comes with a **witness**: a constructive
example. One verdict is a proof; the other is a counterexample. There is no
"probably."

It is worth knowing what is inside, because it explains why relocating the
exponential here was smart rather than just hopeful. An SMT solver is a fast
Boolean-search engine — a **CDCL** SAT core, for *conflict-driven clause
learning*: it guesses, derives a contradiction, and crucially *learns a new
clause from each contradiction* so it never makes that family of mistakes
again — coupled to specialized **theory solvers** that know arithmetic and
arrays. They negotiate in a loop (the architecture is called **DPLL(T)**): the
Boolean engine proposes, the theory engines check consistency and push back
with new constraints, repeat. This learning-driven search routinely
annihilates the 2ⁿ space by proving entire regions impossible in a single
deduction, instead of visiting them. That is *why* Stage 5 shoved the
explosion in here: this engine fights exponentials for a living and usually
wins.

The Prover does not hand-build this; it uses the field's best, primarily **Z3**
(Microsoft Research) and **CVC5**, often several at once in a portfolio —
different solvers are fast on different formulas, so you race them and take the
first verdict.

None of that is loose description. Every logical node knows how to print itself
as SMT-LIB (the solvers' standard input language):

```kotlin
// CertoraProver/src/main/kotlin/vc/data/LogicExpression.kt:101
sealed class LExpression : AmbiSerializable {
    abstract fun toSMTLib(toSmtLibData: ToSmtLibData, script: ISmtScript): SmtExp
```

…and the SMT commands are emitted by tiny, literal serializers:

```kotlin
// CertoraProver/lib/SMTLIBUtils/src/main/kotlin/smtlibutils/data/Cmd.kt:81
data class Assert(val e: SmtExp, ...) { override fun toString() = "($keyword $e)"   // keyword = "assert"
data class DeclareFun(val name: String, val param_sorts: List<Sort>, val result_sort: Sort, ...) {
    override fun toString() = "(declare-fun $name (${param_sorts...}) $result_sort)"
```

The real solver invocations are equally concrete — Z3 and CVC5, each driven
over stdin with specific flags:

```kotlin
// .../solver/Z3SolverInfo.kt:51   →  z3 -in
// .../solver/CVC5SolverInfo.kt:54 →  cvc5 --lang smt2 --dag-thresh=0 -q
```

And the portfolio is not rhetorical. For this one tiny rule, the Prover wrote
**25** SMT files — the same property handed to different solvers and tactics,
in two logics, racing:

```
What the Prover emitted (the formulas/ directory, 25 files):

  …withdraw_decreases_balance-QF_UFLIA.smt2     (linear encoding)
  …withdraw_decreases_balance-QF_UFNIA.smt2     (nonlinear encoding)
  generic_…_z3:lia2.smt2   generic_…_z3:arith2.smt2   generic_…_z3:eq1.smt2
  generic_…_cvc5:nonlin.smt2   generic_…_cvc5:nonlinNoDio.smt2   …
```

That is the "race them and take the first verdict" sentence, as a directory
listing.

Now collapse it back onto the meaning we engineered in Stage 5:

- **UNSAT** → the formula can never be true → no execution breaks the rule →
  **proven**, for every caller, every amount, every order, within the bound.
  The Prover reports **Verified**.
- **SAT** → values exist that make it true → those values are a concrete,
  reproducible way your code does the wrong thing.

### Stage 7 — When it fails, you get the exact recipe

On SAT, the solver returns a **model**: specific values for every variable that
jointly make the bad formula true. The Prover replays that model through the
program — `CallInputsAndOutputs` in
`src/main/kotlin/report/calltrace/` walks the trace pulling each value out of
the `CounterexampleModel` — and reconstructs a human-readable **counterexample**:
a step-by-step *call trace* of which call, by whom, with which inputs, from
which starting state, breaks your rule.

This is categorically better than "a test failed." A failing test is a single
observed symptom. A counterexample is a *constructive disproof* of your
universal claim — the smallest complete recipe for the failure, produced by
deduction, not luck.

---

## 8. What the Prover actually says about our vault

We did not imagine this part. We ran the buggy `Vault` against
`withdraw_decreases_balance` with the Prover built from this repository:

```
$ certoraRun.py Vault.conf --jar $CERTORA/emv.jar
```

The buggy `withdraw` never touches `balance`, so the solver returned SAT almost
instantly. Here is the verdict table, verbatim:

```
What the Prover emitted (Reports/Results.txt):

  |Rule name                  |Verified     | Local vars        |
  |---------------------------|-------------|-------------------|
  |envfreeFuncsStaticCheck    |Not violated | (unsat)           |
  |withdraw_decreases_balance |Violated     | Vault=15          |
  |                           |(sat)        | amount=2          |
  |                           |             | balanceAfter=3    |
  |                           |             | balanceBefore=3   |
  |                           |             | e.msg.sender=0x2710|
  |                           |             | e.block.number=6  |
  |                           |             | e.block.timestamp=5|
```

```
What the Prover emitted (Reports/output.json):

  { "rules": { "withdraw_decreases_balance": "FAIL" } }
```

And it did not stop at "FAIL" — it reconstructed the exact run from the
solver's model into a readable trace (trimmed, but verbatim):

```
What the Prover emitted (Reports/ctpp_…withdraw_decreases_balance.txt):

  Storage State
      Vault: balance[0x2710]: 3
  [Label] env e
  [Label] balanceBefore = Vault.balanceOf(a=e.msg.sender)
      [Load] Load from Vault.balance[0x2710] ↪ 3
  [Label] Vault.withdraw(e, amount)
      [Internal] (internal) Vault.withdraw(amount=2)
      [Load] Load from Vault.balance[0x2710] ↪ 3
      [TransferInstance] sender: Vault; receiver: 0x2710; transferred amount: 2
      [Summary] /* Vault.sol:15 */ payable(msg.sender).transfer(amount)
  [Label] balanceAfter = Vault.balanceOf(a=e.msg.sender)
      [Load] Load from Vault.balance[0x2710] ↪ 3
  [Label] assert balanceAfter == balanceBefore - to_mathint(amount)
      -- CVL model: balanceAfter ~~> 0x3
```

Read what the adversary actually did. It never deposited and never called
twice. It simply *posited* an account `0x2710` already holding `3` — legal,
because we left the starting state free — chose `amount = 2`, let `withdraw`
succeed, and the post-withdraw load still reads `3`. The assertion wanted
`3 == 3 - 2`. The same flaw that, unbounded in the wild, drains the whole vault
has collapsed to one concrete, irrefutable trace the machine wrote itself.

The fix is one line — debit the ledger:

```solidity
function withdraw(uint256 amount) public {
    require(balance[msg.sender] >= amount, "not enough funds");
    balance[msg.sender] -= amount;            // <-- the missing line
    payable(msg.sender).transfer(amount);
}
```

Now the reveal that rewards the careful reader. That line did not just go *in*;
it went in *before* `transfer`. Recall Stage 3: an external call hands control
to possibly-hostile code that may **reenter** `withdraw` before it returns. If
we debited *after* the call, an attacker's contract could re-enter while
`balance` still reads the old value and drain everything — state correct on
paper, catastrophe in practice. (A purist will note that `.transfer()` forwards
only a 2300-gas stipend, too little to re-enter — true, but that is a *fragile*
defense: it silently breaks if EVM gas costs change or if the code is ever
refactored to `.call`. It is exactly the kind of unstated, assumption-laden
safety argument that a prover forces into the open and pins down mechanically.)
The robust guarantee is structural: update state *before* the external
interaction. That discipline has a name, **checks-effects-interactions**, and
its absence is the exact shape of the 2016 DAO hack that drained roughly $60
million and split Ethereum into two chains. The one-line fix is not bookkeeping
hygiene; it is a load-bearing security invariant, and the line *order* is part
of the fix. A reader who only saw "add a subtraction" missed half of it.

We did not imagine this part either. That fixed contract is
`CertoraProver/Public/TestEVM/ClaudeVaultExample/VaultFixed.sol`; we ran the
*same* spec against it. The solver worked the logic to **UNSAT**:

```
What the Prover emitted (fixed run, Reports/Results.txt + output.json):

  |withdraw_decreases_balance |Not violated |
  |                           |(unsat)      |

  Verified: withdraw_decreases_balance
  { "rules": { "withdraw_decreases_balance": "SUCCESS" } }
```

`unsat` is the whole point: there is no caller, no starting balance, no amount,
no ordering, within the bound, that makes "a successful withdrawal fails to
debit by exactly the amount" true. The Prover prints **Verified**. (It also ran
an automatic non-vacuity check — `rule_not_vacuous` came back `sat` — confirming
the rule is not trivially true because some path was accidentally unreachable.
The Prover guards against you fooling yourself, not just against the contract.)

That word now carries a precise, strong meaning, and you can state its exact
shape: *proven, by deduction, for the entire space of inputs and states, with
respect to this stated property, up to the loop bound, given a faithful model
of the EVM.* Every clause in that sentence was earned by a stage above. That is
the difference between hoping and knowing — and you now know precisely what the
knowing rests on.

---

## 9. The honest edges (a strong tool, drawn accurately)

Mastery of a tool includes its limits. The sharp ones, stated without
softening:

- **You only get the properties you write.** The Prover proves *your* rules and
  nothing else. Unspecified behavior is unconstrained. "Verified" always means
  "against this spec." Writing properties that actually capture intent is the
  genuinely hard, irreducibly human part — the code is now the easy half.

- **Soundness vs. completeness — know which you have.** A **sound** method
  never says "correct" when it isn't. A **complete** method never raises a
  false alarm. You almost never get both, and the right question about any
  verification tool is *which direction does it err?* Within its model and
  bound, the Prover's path reasoning is precise — but the conservative
  treatment of hostile external calls (assume the worst) is an
  *overapproximation*: sound, yet capable of flagging a "bug" that the real,
  more constrained world would never allow. And soundness is not free — it is
  *engineered*. A comment in the VC generator is unusually candid that a naive
  modeling choice around hashes can backfire:

  ```kotlin
  // CertoraProver/src/main/kotlin/vc/gen/LeinoWP.kt:73  (a /** ... */ doc comment)
   * ...thus adding axioms for those breaks solving. (More precisely: it leads
   * to spurious conflicts in the SMT solver, and thus to incorrect UNSAT results)
  ```

  Read that: an *incorrect UNSAT* is a false "Verified" — the worst outcome a
  prover can have. The implementers know exactly where that lurks and carve
  around it deliberately. That is what real soundness looks like up close: not
  a guarantee handed down, but a hazard tracked by hand. Knowing this is the
  difference between trusting output and understanding it.

- **The bound is real.** Bounded model checking proves up to *k* loop
  iterations. Beyond *k* is, by construction, unproven. Always know your *k*.

- **Some honest formulas time out.** This is not hypothetical: recall that the
  query the Prover dumped for our *trivial* rule already announced
  `(set-logic QF_UFNIA)` — the **N** is nonlinear integer arithmetic, which is
  undecidable in general. Our formula was easy; multiply two unknown values in
  a real contract and the same logic can return "unknown" instead of a clean
  verdict. The last line of that very file was `(get-info :reason-unknown)` —
  the Prover is *built expecting* this answer. The wall from §5 was relocated
  and fought brilliantly; it was never abolished.

- **The trusted base shrank; it did not vanish.** You no longer trust `solc`.
  You still trust the Prover's EVM model and the SMT solver. A smaller, sharper
  thing to trust — which is the entire game in high-assurance engineering — but
  not nothing.

None of this dulls the achievement; it sharpens it. Verification does not prove
your code is *good*. It proves a precise mathematical relationship between your
code and a property you stated, and it tells you exactly what that relationship
does and does not cover. For a program that holds strangers' money and can
never be patched, an exactly-known guarantee beats an unbounded hope every
single time.

---

## 10. The whole arc, in one breath

Step all the way back. We met a program that looked correct and passed a test.
One second of suspicion exposed a money-printing bug that testing was
structurally unfit to catch, because testing samples a measure-zero sliver of
an unbounded space. We wanted certainty over the whole space — and ran straight
into a theorem proving that certainty, *in full generality*, is impossible.

We did not defeat that theorem. Nobody can. We did something more interesting:
we **changed the question until it became answerable** — bounding the infinite
part, modeling a hostile real machine exactly inside decidable logic,
collapsing a combinatorial explosion of paths into one compact formula, and
firing the world's best deductive engines at it — and then we answered the new
question with the full force of mathematical proof. When the code was broken,
that machinery handed back the precise recipe for the break. When it was fixed,
it handed back a theorem.

That is formal verification. Not a stronger test — a different epistemology.
Testing tells you a program worked the times you looked. Verification tells you
what is *true* about a program for all the times you can't. Start at the bottom
of a single broken `withdraw`, follow it up through `solc`, bytecode, TAC, a
faithful model of a hostile machine, one compact formula, and a solver's
verdict — and the oldest weak sentence in software, "it passed the tests,"
turns into something an engineer can finally stand behind: *it is proven, and
here is exactly what that proof covers.*

---

## 11. Glossary — every brick, one line each

- **Smart contract** — a program on a shared blockchain; runs as written and
  usually cannot be changed once deployed.
- **Solidity** — the dominant human-readable language for smart contracts.
- **Mapping** — a key→value lookup table (here: account → balance).
- **`require` / revert** — a guard; if it fails, the call stops and is undone
  as if it never happened.
- **Testing** — running a program on chosen inputs; samples the space.
- **Halting problem / Rice's theorem / undecidable** — the proof that no
  algorithm can decide non-trivial behavioral questions about *all* programs.
- **Formal verification** — proving, by machine-checked logic, that a property
  holds for *every* input and state (within a stated model and bound).
- **Bounded model checking** — verifying up to a fixed number of loop
  iterations; the deliberate trade that buys decidability.
- **Certora Prover** — a tool that formally verifies smart contracts.
- **CVL / rule / `assert` / `env` / symbolic input** — the language for stating
  properties; one property; the claim that must hold; the "any caller/context"
  handle; a variable standing for *every* value at once.
- **Compiler / `solc`** — translator from a high-level language to a lower one;
  `solc` turns Solidity into EVM bytecode.
- **Trusted computing base (TCB)** — everything you must trust for a guarantee
  to hold; smaller is stronger; verifying bytecode evicts `solc` from it.
- **EVM** — the simple simulated machine that actually runs contracts.
- **Bytecode** — the program as the EVM's tiny native instructions; what truly
  runs.
- **Decompile / lift** — recover structured, analyzable code from raw bytecode.
- **TAC (Three Address Code)** — one operation per line into one variable; the
  single-assignment shape that turns a program into algebra; shared by code and
  spec.
- **Theory of arrays** — decidable logic of `read`/`write` on a map; models
  unbounded storage with two axioms.
- **Uninterpreted function** — a function with no definition, given only the
  properties you assume (Keccak modeled as injective).
- **Bit-vector theory** — logic over fixed-width integers with exact hardware
  wraparound; models 256-bit modular arithmetic precisely.
- **Reentrancy / checks-effects-interactions** — an external call reentering
  before you finished; the discipline of updating state *before* external
  calls; the DAO-hack bug class.
- **Static analysis** — learning facts about code without running it.
- **Loop unrolling** — replacing a loop with a fixed number of body copies to
  stay finite.
- **Verification condition** — one compact formula, satisfiable exactly when
  some execution breaks the rule (weakest-precondition reasoning).
- **Symbolic execution** — exploring paths with symbols instead of concrete
  values; the path-enumeration approach the VC trick avoids.
- **SMT solver / SAT / UNSAT** — engine deciding whether a formula over
  decidable theories can be true (SAT, with a witness) or never (UNSAT, a
  proof); core is **CDCL** Boolean search plus **theory solvers** in the
  **DPLL(T)** loop; real ones: **Z3**, **CVC5**.
- **DSA / single assignment** — every variable written exactly once; the form a
  program must be in before weakest-precondition VC generation can run on it.
- **Weakest-precondition VC (Barnett–Leino, PASTE 2005)** — the named algorithm
  the Prover uses (`LeinoWP`) to turn a single-assignment program into one
  compact formula instead of one-per-path.
- **SMT-LIB** — the solvers' standard text input language; every `LExpression`
  serializes itself to it via `toSMTLib`.
- **QF_UFLIA / QF_UFNIA** — the SMT logics the Prover selects per query:
  Quantifier-Free, Uninterpreted Functions, Linear / Nonlinear Integer
  Arithmetic. The **N** (nonlinear) is the undecidable one.
- **Nonlinear integer arithmetic** — multiplying unknowns; undecidable; the
  honest source of "unknown"/timeout verdicts.
- **Soundness vs. completeness** — never wrongly says "correct" vs. never
  raises a false alarm; know which way your tool errs.
- **Model / counterexample / call trace** — the SAT witness, replayed into a
  concrete step-by-step recipe for the failure; a constructive disproof.
