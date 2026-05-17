// SPDX-License-Identifier: GPL-3.0
pragma solidity ^0.7.0;

contract Vault {
    mapping(address => uint256) public balance;

    // Put money in. Whatever you send is credited to you.
    function deposit() public payable {
        balance[msg.sender] += msg.value;
    }

    // Take money out -- but only up to what you have.
    function withdraw(uint256 amount) public {
        require(balance[msg.sender] >= amount, "not enough funds");
        payable(msg.sender).transfer(amount);
        // BUG: we never do `balance[msg.sender] -= amount;`
    }

    function balanceOf(address a) public view returns (uint256) {
        return balance[a];
    }
}
