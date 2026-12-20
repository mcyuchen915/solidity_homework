// SPDX-License-Identifier: MIT
pragma solidity ^0.8.34;

// 导入OpenZeppelin的Ownable合约，实现仅所有者权限控制
import "@openzeppelin/contracts/access/Ownable.sol";

// 讨饭合约，继承Ownable实现权限管理
contract BeggingContract is Ownable {
    // 映射：捐赠者地址 => 累计捐赠金额（单位：wei）
    mapping(address => uint256) public donations;
    // 捐赠者列表
    address[] public donationList;
    // 3、时间限制：仅在指定时间段内可捐赠
    uint256 public donateStartTime; // 捐赠开始时间（部署合约时初始化）
    uint256 public donateEndTime;   // 捐赠结束时间
    
    // 1、捐赠事件：记录每次捐赠的地址和金额（indexed便于检索）
    event Donation(address indexed donor, uint256 amount);
    // 直接转账接收事件
    event Received(address indexed sender, uint256 amount);
    // 提现事件
    event Withdraw(address indexed owner, uint256 amount);


    // 构造函数：初始化合约所有者（继承Ownable，默认部署者为所有者）+ 捐赠时间范围
    constructor(uint256 duration) Ownable(msg.sender) {
        require(duration >= 60, "Duration must be ge 1 minute");
        donateStartTime = block.timestamp; // 部署时的区块时间
        donateEndTime = block.timestamp + duration; 
    }

    // 1. 捐赠函数：接收以太币并记录捐赠信息
    function donate() public payable {
        // 校验：捐赠金额必须大于0
        require(msg.value > 0, "Donation amount must be greater than 0");
        // 校验：仅在指定时间内可捐赠【额外挑战3】
        require(
            block.timestamp >= donateStartTime && block.timestamp <= donateEndTime,
            "Donation is only allowed during the specified time duration"
        );

        // 首次捐赠才记录到 donationList，避免同一捐赠者重复入榜
        if (donations[msg.sender] == 0) {
            donationList.push(msg.sender);
        }
        // 更新该捐赠者的累计捐赠金额
        donations[msg.sender] += msg.value;
        // 发起捐赠事件，记录捐赠行为
        emit Donation(msg.sender, msg.value);
    }

    // 2. 提取资金函数：仅所有者可提取合约内所有以太币
    function withdraw() public onlyOwner {
        // 获取合约当前余额
        uint256 balance = address(this).balance;
        // 校验：合约余额必须大于0
        require(balance > 0, "No funds to withdraw");

        // 将合约余额转账给所有者
        emit Withdraw(owner(), balance);
        // payable(owner()).transfer(balance);
        (bool ok, ) = payable(owner()).call{value: balance}("");
        require(ok, "Withdraw failed");
    }

    // 3. 查询捐赠金额函数：返回指定地址的累计捐赠金额
    function getDonation(address donor) public view returns (uint256) {
        return donations[donor];
    }

    // 捐赠排行榜：返回捐赠金额前3的地址及金额
    function getTop3Donors() public view returns (
        address[3] memory topAddresses,
        uint256[3] memory topAmounts
    ) {
        // 临时变量存储前3名（初始化为0地址和0金额）
        address[3] memory tempAddresses;
        uint256[3] memory tempAmounts;
        // 捐赠者数组长度
        uint256 len = donationList.length;
        
        for (uint256 i = 0; i < len; i++) {
            address donor = donationList[i];
            uint256 amount = donations[donor];
            // 去重：如果该地址已经在前3名中，跳过（避免同一地址重复上榜）
            bool alreadyIn = false;
            for (uint256 k = 0; k < 3; k++) {
                if (tempAddresses[k] == donor) {
                    alreadyIn = true;
                    break;
                }
            }
            if (alreadyIn) continue;
            // 插入排序：从后往前找插入位置，若 amount 大于当前位置则冒泡后移
            // 即：amount 比第 j 名大，就把它放到第 j 名，原第 j 名及之后依次后移
            for (uint256 j = 0; j < 3; j++) {
                if (amount > tempAmounts[j]) {
                    // 从末尾向前挪动，腾出 j 位置
                    for (uint256 m = 2; m > j; m--) {
                        tempAmounts[m] = tempAmounts[m - 1];
                        tempAddresses[m] = tempAddresses[m - 1];
                    }
                    tempAmounts[j] = amount;
                    tempAddresses[j] = donor;
                    break; // 插入完成，跳出内层循环
                }
            }
        }

        topAddresses = tempAddresses;
        topAmounts = tempAmounts;
        return (topAddresses, topAmounts);
    }

    // 直接转账：只记录 Received 事件，不计入捐赠
    receive() external payable {
        emit Received(msg.sender, msg.value);
    }

    // 未知函数调用：拒绝
    fallback() external payable {
        revert("Fallback function is not allowed");
    }

}