// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.34;
import {Script, console} from "forge-std/Script.sol";
import {Upgrades} from "openzeppelin-foundry-upgrades/Upgrades.sol";
import {Options} from "openzeppelin-foundry-upgrades/Options.sol";
import {MyNFTAuctionV2} from "src/homework03/MyNFTAuctionV2.sol";

contract UpgradeToV2 is Script {
    function run() public {
        Options memory opts;
        opts.unsafeSkipAllChecks = true;
        // 从 .env 读取代理合约地址，MyNFTAuction.sol部署后，获取代理地址，填入.env的PROXY_ADDRESS
        address proxy = vm.envAddress("PROXY_ADDRESS");
        console.log("proxy:", proxy);
        // 部署者私钥
        uint256 deployerKey = vm.envUint("PRIVATE_KEY");
        console.log("deployerKey:", deployerKey);
        // 启动广播
        vm.startBroadcast(deployerKey);
        // Upgrades.prepareUpgrade("MyNFTAuctionV2.sol", opts);
        // 升级合约
        Upgrades.upgradeProxy(
            proxy,
            "MyNFTAuctionV2.sol",
            abi.encodeCall(MyNFTAuctionV2.initializeV2, (500)), // 手续费5%，上限10%
            opts
        );
        //  停止广播
        vm.stopBroadcast();
    }
}
