// SPDX-License-Identifier: MIT
pragma solidity ^0.8.34;

import {Test} from "forge-std/Test.sol";
import {BinarySearch} from "src/homework01/BinarySearch.sol";

contract BinarySearchTest is Test {
    BinarySearch private search;

    function setUp() public {
        search = new BinarySearch();
    }

    function _sorted() private pure returns (uint256[] memory arr) {
        arr = new uint256[](5);
        arr[0] = 1;
        arr[1] = 3;
        arr[2] = 5;
        arr[3] = 7;
        arr[4] = 9;
    }

    function test_FoundAtBeginning() public view {
        assertTrue(search.binarySearch(_sorted(), 1));
    }

    function test_FoundInMiddle() public view {
        assertTrue(search.binarySearch(_sorted(), 5));
    }

    function test_FoundAtEnd() public view {
        assertTrue(search.binarySearch(_sorted(), 9));
    }

    function test_SingleElementFound() public view {
        uint256[] memory arr = new uint256[](1);
        arr[0] = 42;
        assertTrue(search.binarySearch(arr, 42));
    }

    function test_SingleElementNotFound() public view {
        uint256[] memory arr = new uint256[](1);
        arr[0] = 42;
        assertFalse(search.binarySearch(arr, 7));
    }

    function test_EmptyArray() public view {
        uint256[] memory arr = new uint256[](0);
        assertFalse(search.binarySearch(arr, 5));
    }

    function test_TargetSmallerThanMin() public view {
        assertFalse(search.binarySearch(_sorted(), 0));
    }

    function test_TargetLargerThanMax() public view {
        assertFalse(search.binarySearch(_sorted(), 100));
    }

    function test_TargetBetweenValues() public view {
        assertFalse(search.binarySearch(_sorted(), 4));
    }

    function test_DuplicateValues() public view {
        uint256[] memory arr = new uint256[](5);
        arr[0] = 1;
        arr[1] = 2;
        arr[2] = 2;
        arr[3] = 2;
        arr[4] = 3;
        assertTrue(search.binarySearch(arr, 2));
    }
}
