// SPDX-License-Identifier: BSD-3-Clause
pragma solidity 0.8.35;

// The original is found at compound-contract/contracts/CTokenInterfaces.sol
/// @title CTokenInterface — Minimal interface so Comptroller can call CToken
interface CTokenInterface {
    function getAccountSnapshot(address account) external view returns (uint256, uint256, uint256, uint256);
}
