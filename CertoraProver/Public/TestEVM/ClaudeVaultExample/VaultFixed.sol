// SPDX-License-Identifier: GPL-3.0
pragma solidity ^0.7.0;

contract VaultFixed {
    mapping(address => uint256) public balance;

    // Put money in. Whatever you send is credited to you.
    function deposit() public payable {
        balance[msg.sender] += msg.value;
    }

    // Take money out -- but only up to what you have.
    function withdraw(uint256 amount) public {
        require(balance[msg.sender] >= amount, "not enough funds");
        balance[msg.sender] -= amount;            // the missing line, before the external call
        payable(msg.sender).transfer(amount);
    }

    function balanceOf(address a) public view returns (uint256) {
        return balance[a];
    }
}
