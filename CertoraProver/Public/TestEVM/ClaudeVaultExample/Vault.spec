// Property: a successful withdraw must reduce the caller's recorded
// balance by exactly the amount withdrawn -- for every caller, every
// amount, every starting state.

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
