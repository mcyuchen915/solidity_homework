// SPDX-License-Identifier: MIT
pragma solidity ^0.8.34;

import {Test} from "forge-std/Test.sol";
import {MergeSortedArray} from "src/homework01/MergeSortedArray.sol";

contract MergeSortedArrayTest is Test {
    MergeSortedArray private merger;

    function setUp() public {
        merger = new MergeSortedArray();
    }

    // ==================== 辅助函数 ====================

    function _arr(uint256[] memory values) private pure returns (uint256[] memory) {
        return values;
    }

    function _arr1(uint256 a) private pure returns (uint256[] memory arr) {
        arr = new uint256[](1);
        arr[0] = a;
    }

    function _arr2(uint256 a, uint256 b) private pure returns (uint256[] memory arr) {
        arr = new uint256[](2);
        arr[0] = a;
        arr[1] = b;
    }

    function _arr3(uint256 a, uint256 b, uint256 c) private pure returns (uint256[] memory arr) {
        arr = new uint256[](3);
        arr[0] = a;
        arr[1] = b;
        arr[2] = c;
    }

    function _arr5(uint256 a, uint256 b, uint256 c, uint256 d, uint256 e) private pure returns (uint256[] memory arr) {
        arr = new uint256[](5);
        arr[0] = a;
        arr[1] = b;
        arr[2] = c;
        arr[3] = d;
        arr[4] = e;
    }

    function _empty() private pure returns (uint256[] memory) {
        return new uint256[](0);
    }

    /// @dev 断言两个数组长度与每个元素完全一致
    function _assertArrayEq(uint256[] memory actual, uint256[] memory expected) private pure {
        assertEq(actual.length, expected.length, "length mismatch");
        for (uint256 i = 0; i < expected.length; i++) {
            assertEq(actual[i], expected[i], "element mismatch");
        }
    }

    /// @dev 断言结果非空、长度正确且升序
    function _assertSortedResult(uint256[] memory result, uint256 expectedLength) private pure {
        assertEq(result.length, expectedLength);
        for (uint256 i = 1; i < result.length; i++) {
            assertLe(result[i - 1], result[i], "result must be sorted");
        }
    }

    // ==================== 正常场景 ====================

    function test_MergeTwoSortedArrays() public view {
        // [1,3,5] + [2,4] => [1,2,3,4,5]
        uint256[] memory result = merger.merge(_arr3(1, 3, 5), _arr2(2, 4));
        _assertArrayEq(result, _arr5(1, 2, 3, 4, 5));
    }

    function test_MergeWithDuplicates() public view {
        // 重复元素应保持相同的多重集合
        uint256[] memory result = merger.merge(_arr3(1, 2, 2), _arr3(2, 3, 3));
        _assertSortedResult(result, 6);
        assertEq(result[0], 1);
        assertEq(result[5], 3);
    }

    function test_MergeSingleElements() public view {
        // [10] + [5] => [5,10]
        uint256[] memory result = merger.merge(_arr1(10), _arr1(5));
        _assertArrayEq(result, _arr2(5, 10));
    }

    function test_MergeNonOverlappingRanges() public view {
        // [1,2] + [100,200] => [1,2,100,200]
        uint256[] memory result = merger.merge(_arr2(1, 2), _arr2(100, 200));
        assertEq(result.length, 4);
        assertEq(result[0], 1);
        assertEq(result[1], 2);
        assertEq(result[2], 100);
        assertEq(result[3], 200);
    }

    function test_MergeIdenticalArrays() public view {
        uint256[] memory result = merger.merge(_arr3(1, 3, 5), _arr3(1, 3, 5));
        assertEq(result.length, 6);
        assertEq(result[0], 1);
        assertEq(result[1], 1);
        assertEq(result[2], 3);
        assertEq(result[3], 3);
        assertEq(result[4], 5);
        assertEq(result[5], 5);
    }

    // ==================== 空数组场景（本次重点） ====================

    /// @dev ([], [1,2,3]) => [1,2,3]：左侧为空，合法
    function test_MergeEmptyLeftArray() public view {
        uint256[] memory result = merger.merge(_empty(), _arr3(1, 2, 3));
        _assertArrayEq(result, _arr3(1, 2, 3));
    }

    /// @dev ([1,2,3], []) => [1,2,3]：右侧为空，合法
    function test_MergeEmptyRightArray() public view {
        uint256[] memory result = merger.merge(_arr3(1, 2, 3), _empty());
        _assertArrayEq(result, _arr3(1, 2, 3));
    }

    /// @dev 单元素 + 空数组
    function test_MergeSingleElementWithEmpty() public view {
        _assertArrayEq(merger.merge(_arr1(7), _empty()), _arr1(7));
        _assertArrayEq(merger.merge(_empty(), _arr1(7)), _arr1(7));
    }

    /// @dev ([], []) => revert "empty arrays"
    function test_RevertBothEmptyArrays() public {
        vm.expectRevert("empty arrays");
        merger.merge(_empty(), _empty());
    }

    // ==================== Fuzz ====================

    function testFuzz_MergedLengthIsSum(uint8 leftLen, uint8 rightLen) public view {
        uint256 l = bound(leftLen, 1, 20);
        uint256 r = bound(rightLen, 1, 20);

        uint256[] memory left = new uint256[](l);
        uint256[] memory right = new uint256[](r);
        for (uint256 i = 0; i < l; i++) left[i] = i * 2;
        for (uint256 i = 0; i < r; i++) right[i] = i * 2 + 1;

        uint256[] memory result = merger.merge(left, right);
        _assertSortedResult(result, l + r);
    }

    function testFuzz_EmptySideReturnsOther(uint8 len) public view {
        uint256 n = bound(len, 1, 20);
        uint256[] memory arr = new uint256[](n);
        for (uint256 i = 0; i < n; i++) arr[i] = i;

        _assertArrayEq(merger.merge(_empty(), arr), arr);
        _assertArrayEq(merger.merge(arr, _empty()), arr);
    }
}
