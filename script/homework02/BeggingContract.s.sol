// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.34;
import {Script, console} from "forge-std/Script.sol";


contract MyNFTAuctionScript is Script {

    function setUp() public {}

    function run() public {
        uint256 deployerKey = vm.envUint("PRIVATE_KEY");
        address owner = vm.envAddress("OWNER_ADDRESS");

        vm.startBroadcast(deployerKey);
        // 部署BeggingContract，暂定duration 5天
        BeggingContract beggingContract = new BeggingContract(5 * 24 * 3600);
        console.log("BeggingContract deployed at:", address(beggingContract));
        vm.stopBroadcast();
    }
}