// SPDX-License-Identifier: MIT
pragma solidity ^0.8.34;

import {Test} from "forge-std/Test.sol";
import {Voting} from "src/homework01/Voting.sol";

contract VotingTest is Test {
    Voting private voting;

    address private constant OWNER = address(0x1);
    address private constant ALICE = address(0xA11CE);
    address private constant BOB = address(0xB0B);

    function setUp() public {
        string[] memory candidates = new string[](3);
        candidates[0] = "Alice";
        candidates[1] = "Bob";
        candidates[2] = "Charlie";

        vm.prank(OWNER);
        voting = new Voting(candidates);
    }

    // ==================== 初始化 ====================

    function test_InitialState() public view {
        assertEq(voting.owner(), OWNER);
        assertEq(voting.currentRound(), 1);
        assertEq(voting.candidateList(0), "Alice");
        assertEq(voting.candidateList(2), "Charlie");
    }

    function test_InitialVotesAreZero() public view {
        assertEq(voting.getVotes("Alice"), 0);
        assertEq(voting.votesReceived("Bob"), 0);
        assertEq(voting.voterRound(ALICE), 0);
    }

    // ==================== 正常投票 ====================

    function test_VoteSuccess() public {
        vm.prank(ALICE);
        voting.vote("Alice");

        assertEq(voting.getVotes("Alice"), 1);
        assertEq(voting.voterRound(ALICE), 1);
    }

    function test_VoteEmitsEvent() public {
        vm.expectEmit(true, false, false, true);
        emit Voting.Voted(ALICE, "Bob", 1);

        vm.prank(ALICE);
        voting.vote("Bob");
    }

    function test_MultipleVotersSameCandidate() public {
        vm.prank(ALICE);
        voting.vote("Charlie");
        vm.prank(BOB);
        voting.vote("Charlie");

        assertEq(voting.getVotes("Charlie"), 2);
    }

    function test_DifferentRounds() public {
        vm.prank(ALICE);
        voting.vote("Alice");

        vm.prank(OWNER);
        voting.resetVotes();

        vm.prank(ALICE);
        voting.vote("Bob");

        assertEq(voting.getVotes("Alice"), 0);
        assertEq(voting.getVotes("Bob"), 1);
        assertEq(voting.currentRound(), 2);
    }

    // ==================== 异常边界 ====================

    function test_RevertUnknownCandidate() public {
        vm.prank(ALICE);
        vm.expectRevert("Candidate does not exist.");
        voting.vote("Unknown");
    }

    function test_RevertDuplicateVoteInSameRound() public {
        vm.prank(ALICE);
        voting.vote("Alice");

        vm.prank(ALICE);
        vm.expectRevert("You have already voted in this round.");
        voting.vote("Bob");
    }

    function test_RevertResetVotesByNonOwner() public {
        vm.prank(ALICE);
        vm.expectRevert("Not authorized: Only owner");
        voting.resetVotes();
    }

    function test_ResetVotesByOwner() public {
        vm.prank(ALICE);
        voting.vote("Alice");
        vm.prank(BOB);
        voting.vote("Bob");

        vm.expectEmit(false, false, false, true);
        emit Voting.Reset(2);

        vm.prank(OWNER);
        voting.resetVotes();

        assertEq(voting.getVotes("Alice"), 0);
        assertEq(voting.getVotes("Bob"), 0);
        assertEq(voting.currentRound(), 2);
    }

    function test_EmptyCandidateList() public {
        string[] memory empty = new string[](0);
        Voting emptyVoting = new Voting(empty);

        vm.expectRevert("Candidate does not exist.");
        emptyVoting.vote("Alice");
    }

    // ==================== Fuzz ====================

    function testFuzz_VoteCountNeverExceedsVoterCount(uint8 voterCount) public {
        uint256 n = bound(voterCount, 1, 20);
        for (uint256 i = 0; i < n; i++) {
            vm.prank(vm.addr(i + 1));
            voting.vote("Alice");
        }
        assertEq(voting.getVotes("Alice"), n);
    }
}
