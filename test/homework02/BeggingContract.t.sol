// SPDX-License-Identifier: MIT
pragma solidity ^0.8.34;

import {Test} from "forge-std/Test.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {BeggingContract} from "src/homework02/BeggingContract.sol";

interface IBeggingFallback {
    function nonExistentFunction() external payable;
}

contract BeggingContractTest is Test {
    BeggingContract private begging;

    address private  OWNER = address(0xf39Fd6e51aad88F6F4ce6aB8827279cffFb92266);
    address private constant DONOR_A = address(0x70997970C51812dc3A010C7d01b50e0d17dc79C8);
    address private constant DONOR_B = address(0x3C44CdDdB6a900fa2b585dd299e03d12FA4293BC);
    address private constant DONOR_C = address(0x90F79bf6EB2c4f870365E785982E1f101E93b906);
    address private constant DONOR_D = address(0x15d34AAf54267DB7D7c367839AAf71A00a2C6A65);
    address private constant DONOR_E = address(0x9965507D1a55bcC2695C58ba16FB37d819B0A4dc);
    address private constant STRANGER = address(0x976EA74026E726554dB657fA54763abd0C3a0aa9);

    uint256 private constant DURATION_SECONDS = 12 hours; // 捐赠窗口12小时（单位：秒）

    function setUp() public {
        // 固定起始时间，避免边界测试受部署时刻影响
        vm.warp(1000 days);
        vm.prank(OWNER);
        begging = new BeggingContract(DURATION_SECONDS);

        vm.deal(DONOR_A, 100 ether);
        vm.deal(DONOR_B, 100 ether);
        vm.deal(DONOR_C, 100 ether);
        vm.deal(DONOR_D, 100 ether);
        vm.deal(DONOR_E, 100 ether);
        vm.deal(STRANGER, 100 ether);
    }
    // ==================== 辅助函数 ====================

    function _donate(address donor, uint256 amount) private {
        vm.prank(donor);
        begging.donate{value: amount}();
    }

    function _donateOn(BeggingContract target, address donor, uint256 amount) private {
        vm.prank(donor);
        target.donate{value: amount}();
    }

    // ==================== 构造函数 / 初始化 ====================

    function test_Constructor_SetsOwnerAndWindow() public view {
        assertEq(begging.owner(), OWNER);
        assertEq(begging.donateStartTime(), block.timestamp);
        assertEq(begging.donateEndTime(), block.timestamp + DURATION_SECONDS);
    }

    function test_Constructor_MinimumDurationWindow() public {
        vm.prank(OWNER);
        BeggingContract min = new BeggingContract(60);
        assertEq(min.donateStartTime(), block.timestamp);
        assertEq(min.donateEndTime(), block.timestamp + 60);

        // 窗口结束那一刻仍可捐赠
        vm.warp(min.donateEndTime());
        _donateOn(min, DONOR_A, 1 ether);
        assertEq(min.getDonation(DONOR_A), 1 ether);

        // 窗口结束后拒绝捐赠
        vm.warp(min.donateEndTime() + 1);
        vm.prank(DONOR_A);
        vm.expectRevert("Donation is only allowed during the specified time duration");
        min.donate{value: 1 ether}();
    }

    function test_Constructor_RevertDurationTooShort() public {
        vm.prank(OWNER);
        vm.expectRevert("Duration must be gt 60 seconds");
        new BeggingContract(0);

        vm.prank(OWNER);
        vm.expectRevert("Duration must be gt 60 seconds");
        new BeggingContract(59);
    }

    // ==================== donate：正常场景 ====================

    function test_Donate_Success() public {
        _donate(DONOR_A, 1 ether);
        assertEq(begging.getDonation(DONOR_A), 1 ether);
        assertEq(begging.donations(DONOR_A), 1 ether);
        assertEq(address(begging).balance, 1 ether);
    }

    function test_Donate_EmitsDonationEvent() public {
        vm.expectEmit(true, false, false, true);
        emit BeggingContract.Donation(DONOR_A, 1 ether);
        _donate(DONOR_A, 1 ether);
    }

    function test_Donate_AccumulatesSameDonor() public {
        vm.startPrank(DONOR_A);
        begging.donate{value: 1 ether}();
        begging.donate{value: 2 ether}();
        begging.donate{value: 3 ether}();
        vm.stopPrank();

        assertEq(begging.getDonation(DONOR_A), 6 ether);
        assertEq(address(begging).balance, 6 ether);
    }

    function test_Donate_MultipleDonors() public {
        _donate(DONOR_A, 1 ether);
        _donate(DONOR_B, 2 ether);
        _donate(DONOR_C, 3 ether);

        assertEq(begging.getDonation(DONOR_A), 1 ether);
        assertEq(begging.getDonation(DONOR_B), 2 ether);
        assertEq(begging.getDonation(DONOR_C), 3 ether);
        assertEq(address(begging).balance, 6 ether);
    }

    function test_Donate_WithMinimalAmount() public {
        _donate(DONOR_A, 1);
        assertEq(begging.getDonation(DONOR_A), 1);
    }

    /// @dev 验证同一捐赠者只会被记录一次到 donationList
    function test_Donate_RecordsDonorOnlyOnce() public {
        vm.startPrank(DONOR_A);
        begging.donate{value: 1 ether}();
        begging.donate{value: 2 ether}();
        vm.stopPrank();

        assertEq(begging.donationList(0), DONOR_A);
        // 索引 1 应越界回滚，证明没有重复记录
        vm.expectRevert();
        begging.donationList(1);
    }

    // ==================== donate：边界与异常 ====================

    function test_Donate_RevertZeroAmount() public {
        vm.prank(DONOR_A);
        vm.expectRevert("Donation amount must be greater than 0");
        begging.donate{value: 0}();
    }

    function test_Donate_RevertBeforeStartTime() public {
        vm.warp(begging.donateStartTime() - 1);
        vm.prank(DONOR_A);
        vm.expectRevert("Donation is only allowed during the specified time duration");
        begging.donate{value: 1 ether}();
    }

    function test_Donate_SuccessAtStartTime() public {
        vm.warp(begging.donateStartTime());
        _donate(DONOR_A, 1 ether);
        assertEq(begging.getDonation(DONOR_A), 1 ether);
    }

    function test_Donate_SuccessAtEndTime() public {
        vm.warp(begging.donateEndTime());
        _donate(DONOR_A, 1 ether);
        assertEq(begging.getDonation(DONOR_A), 1 ether);
    }

    function test_Donate_RevertAfterEndTime() public {
        vm.warp(begging.donateEndTime() + 1);
        vm.prank(DONOR_A);
        vm.expectRevert("Donation is only allowed during the specified time duration");
        begging.donate{value: 1 ether}();
    }

    function test_Donate_RevertAfterWithdrawStillDonationRecorded() public {
        _donate(DONOR_A, 1 ether);
        vm.prank(OWNER);
        begging.withdraw();

        // 提现后合约余额为 0，但捐赠记录仍保留
        assertEq(address(begging).balance, 0);
        assertEq(begging.getDonation(DONOR_A), 1 ether);
    }

    // ==================== withdraw：权限与场景 ====================

    function test_Withdraw_RevertNonOwner() public {
        _donate(DONOR_A, 1 ether);
        vm.prank(STRANGER);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, STRANGER));
        begging.withdraw();
    }

    function test_Withdraw_RevertZeroBalance() public {
        vm.prank(OWNER);
        vm.expectRevert("No funds to withdraw");
        begging.withdraw();
    }

    function test_Withdraw_SuccessAndEmitsEvent() public {
        _donate(DONOR_A, 1 ether);
        _donate(DONOR_B, 2 ether);

        uint256 contractBalance = address(begging).balance;
        uint256 ownerBefore = OWNER.balance;

        vm.expectEmit(true, false, false, true);
        emit BeggingContract.Withdraw(OWNER, contractBalance);

        vm.prank(OWNER);
        begging.withdraw();

        assertEq(address(begging).balance, 0);
        assertEq(OWNER.balance, ownerBefore + contractBalance);
    }

    function test_Withdraw_CanBeCalledMultipleTimesAfterNewDonations() public {
        _donate(DONOR_A, 1 ether);
        vm.prank(OWNER);
        begging.withdraw();
        assertEq(address(begging).balance, 0);

        _donate(DONOR_B, 2 ether);
        vm.prank(OWNER);
        begging.withdraw();
        assertEq(address(begging).balance, 0);
    }

    // ==================== getDonation ====================

    function test_GetDonation_UnknownDonorReturnsZero() public view {
        assertEq(begging.getDonation(STRANGER), 0);
    }

    // ==================== getTop3Donors ====================

    function test_GetTop3Donors_Empty() public view {
        (address[3] memory addrs, uint256[3] memory amounts) = begging.getTop3Donors();
        for (uint256 i = 0; i < 3; i++) {
            assertEq(addrs[i], address(0));
            assertEq(amounts[i], 0);
        }
    }

    function test_GetTop3Donors_OneDonor() public {
        _donate(DONOR_A, 1 ether);

        (address[3] memory addrs, uint256[3] memory amounts) = begging.getTop3Donors();
        assertEq(addrs[0], DONOR_A);
        assertEq(amounts[0], 1 ether);
        assertEq(addrs[1], address(0));
        assertEq(amounts[1], 0);
    }

    function test_GetTop3Donors_DescendingOrder() public {
        _donate(DONOR_A, 1 ether);
        _donate(DONOR_B, 3 ether);
        _donate(DONOR_C, 2 ether);

        (address[3] memory addrs, uint256[3] memory amounts) = begging.getTop3Donors();
        assertEq(addrs[0], DONOR_B);
        assertEq(amounts[0], 3 ether);
        assertEq(addrs[1], DONOR_C);
        assertEq(amounts[1], 2 ether);
        assertEq(addrs[2], DONOR_A);
        assertEq(amounts[2], 1 ether);
    }

    function test_GetTop3Donors_OnlyTop3OfMany() public {
        _donate(DONOR_A, 1 ether);
        _donate(DONOR_B, 5 ether);
        _donate(DONOR_C, 3 ether);
        _donate(DONOR_D, 4 ether);
        _donate(DONOR_E, 2 ether);

        (address[3] memory addrs, uint256[3] memory amounts) = begging.getTop3Donors();
        assertEq(addrs[0], DONOR_B);
        assertEq(amounts[0], 5 ether);
        assertEq(addrs[1], DONOR_D);
        assertEq(amounts[1], 4 ether);
        assertEq(addrs[2], DONOR_C);
        assertEq(amounts[2], 3 ether);
    }

    function test_GetTop3Donors_TiesKeepFirstInserted() public {
        // 相同金额：严格大于才替换，因此先捐赠者排在前面
        _donate(DONOR_A, 1 ether);
        _donate(DONOR_B, 1 ether);
        _donate(DONOR_C, 1 ether);

        (address[3] memory addrs, uint256[3] memory amounts) = begging.getTop3Donors();
        assertEq(addrs[0], DONOR_A);
        assertEq(amounts[0], 1 ether);
        assertEq(addrs[1], DONOR_B);
        assertEq(amounts[1], 1 ether);
        assertEq(addrs[2], DONOR_C);
        assertEq(amounts[2], 1 ether);
    }

    function test_GetTop3Donors_UpdatesAfterAdditionalDonation() public {
        _donate(DONOR_A, 5 ether);
        _donate(DONOR_B, 3 ether);
        _donate(DONOR_C, 1 ether);

        // B 追加捐赠后反超 A
        _donate(DONOR_B, 3 ether);

        (address[3] memory addrs, uint256[3] memory amounts) = begging.getTop3Donors();
        assertEq(addrs[0], DONOR_B);
        assertEq(amounts[0], 6 ether);
        assertEq(addrs[1], DONOR_A);
        assertEq(amounts[1], 5 ether);
        assertEq(addrs[2], DONOR_C);
        assertEq(amounts[2], 1 ether);
    }

    // ==================== receive / fallback ====================

    function test_Receive_EmitsEventAndIncreasesBalance() public {
        vm.expectEmit(false, false, false, true);
        emit BeggingContract.Received(DONOR_A, 1 ether);

        vm.prank(DONOR_A);
        (bool ok,) = address(begging).call{value: 1 ether}("");
        assertTrue(ok);

        assertEq(address(begging).balance, 1 ether);
        // 直接转账不记录到 donations
        assertEq(begging.getDonation(DONOR_A), 0);
    }

    function test_Receive_ZeroValue() public {
        vm.expectEmit(false, false, false, true);
        emit BeggingContract.Received(DONOR_A, 0);

        vm.prank(DONOR_A);
        (bool ok,) = address(begging).call{value: 0}("");
        assertTrue(ok);
        assertEq(address(begging).balance, 0);
    }

    function test_Fallback_RevertsOnUnknownFunction() public {
        vm.prank(DONOR_A);
        vm.expectRevert("Fallback function is not allowed");
        IBeggingFallback(address(begging)).nonExistentFunction{value: 1 ether}();
    }

    function test_Fallback_RevertsOnUnknownFunctionNoValue() public {
        vm.prank(DONOR_A);
        vm.expectRevert("Fallback function is not allowed");
        IBeggingFallback(address(begging)).nonExistentFunction();
    }

    // ==================== Fuzz 测试 ====================

    function testFuzz_Donate(uint96 rawAmount) public {
        uint256 amount = bound(rawAmount, 1, 10 ether);
        _donate(DONOR_A, amount);
        assertEq(begging.getDonation(DONOR_A), amount);
        assertEq(address(begging).balance, amount);
    }

    function testFuzz_DonateAccumulates(uint96 rawA, uint96 rawB) public {
        uint256 a = bound(rawA, 1, 5 ether);
        uint256 b = bound(rawB, 1, 5 ether);

        vm.startPrank(DONOR_A);
        begging.donate{value: a}();
        begging.donate{value: b}();
        vm.stopPrank();

        assertEq(begging.getDonation(DONOR_A), a + b);
    }

    function testFuzz_WithdrawTransfersAll(uint96 rawAmount) public {
        uint256 amount = bound(rawAmount, 1, 10 ether);
        _donate(DONOR_A, amount);

        uint256 ownerBefore = OWNER.balance;
        vm.prank(OWNER);
        begging.withdraw();

        assertEq(OWNER.balance, ownerBefore + amount);
        assertEq(address(begging).balance, 0);
    }
}