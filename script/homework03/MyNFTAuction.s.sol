// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.34;

import {Script, console} from "forge-std/Script.sol";
import {Upgrades} from "openzeppelin-foundry-upgrades/Upgrades.sol";
import {Options} from "openzeppelin-foundry-upgrades/Options.sol";
import {MyNFTAuction} from "src/homework03/MyNFTAuction.sol";
import {MyNFTAuctionV2} from "src/homework03/MyNFTAuctionV2.sol";
import {MyNFT} from "src/homework03/MyNFT.sol";

contract MyNFTAuctionScript is Script {

    function setUp() public {}

    function run() public {
        Options memory opts;
        // opts.unsafeAllow = "constructor";
        opts.unsafeSkipAllChecks = true;
        uint256 deployerKey = vm.envUint("PRIVATE_KEY");
        console.log("deployerKey:", deployerKey);
        address owner = vm.envAddress("OWNER_ADDRESS");
        console.log("owner:", owner);
        vm.startBroadcast(deployerKey);
        // 部署MyNFT
        MyNFT myNFT = new MyNFT();
        console.log("MyNFT deployed at:", address(myNFT));
        
        // 1. 部署 MyNFTAuction（V1）
        MyNFTAuction myNFTAuction = new MyNFTAuction();
        console.log("MyNFTAuction deployed at:", address(myNFTAuction));

        // 2. 部署透明代理，实现合约为 MyNFTAuction（V1）
        address proxyAddress = Upgrades.deployTransparentProxy(
            "MyNFTAuction.sol",
            owner, // ProxyAdmin 的 owner，从.env 读取
            abi.encodeCall(MyNFTAuction.initialize, owner),
            opts
        );
        
        // 获取代理地址，手动填入.env的PROXY_ADDRESS
        console.log("MyNFTAuction proxy deployed at:", proxyAddress);
       
        vm.stopBroadcast();
    }
}
