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


    // 构造函数：初始化合约所有者（继承Ownable，默认部署者为所有者）+ 捐赠时间范围
    constructor(uint256 duration) Ownable(msg.sender) {
        donateStartTime = block.timestamp; // 部署时的区块时间
        donateEndTime = block.timestamp + (duration * 1 days); 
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

        // 更新该捐赠者的累计捐赠金额
        donations[msg.sender] += msg.value;
        // 保存捐赠者
        donationList.push(msg.sender);
        // 发起捐赠事件，记录捐赠行为
        emit Donation(msg.sender, msg.value);
    }

    // 2. 提取资金函数：仅所有者可提取合约内所有以太币
    function withdraw() public onlyOwner {
        // 获取合约当前余额
        uint256 balance = address(this).balance;
        // 校验：合约余额必须大于0
        require(balance > 0, "No funds to withdraw");

        // 将合约余额转账给所有者（transfer内置重入保护，适合小额以太坊）
        payable(owner()).transfer(balance);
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

            // 金额为0的地址直接跳过（防御性，正常不会出现）
            if (amount == 0) continue;

            // 与当前第1名比较
            if (amount > tempAmounts[0]) {
                // 整体后移，插入到第1位
                tempAmounts[2] = tempAmounts[1];
                tempAddresses[2] = tempAddresses[1];
                tempAmounts[1] = tempAmounts[0];
                tempAddresses[1] = tempAddresses[0];
                tempAmounts[0] = amount;
                tempAddresses[0] = donor;
            }
            // 与当前第2名比较
            else if (amount > tempAmounts[1]) {
                tempAmounts[2] = tempAmounts[1];
                tempAddresses[2] = tempAddresses[1];
                tempAmounts[1] = amount;
                tempAddresses[1] = donor;
            }
            // 与当前第3名比较
            else if (amount > tempAmounts[2]) {
                tempAmounts[2] = amount;
                tempAddresses[2] = donor;
            }
        }

        topAddresses = tempAddresses;
        topAmounts = tempAmounts;
        return (topAddresses, topAmounts);
    }

    // 接收以太币的回退函数：直接调用donate，支持不调用函数直接转以太
    receive() external payable {
        donate();
    }

    // 回退函数：兜底接收以太（当调用不存在的函数且带值时触发）
    fallback() external payable {
        donate();
    }

}