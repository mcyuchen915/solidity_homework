// SPDX-License-Identifier: MIT
pragma solidity ^0.8.34;

import {Test} from "forge-std/Test.sol";
import {RomanToInteger} from "src/homework01/RomanToInteger.sol";

contract RomanToIntegerTest is Test {
    RomanToInteger private parser;

    function setUp() public {
        parser = new RomanToInteger();
    }

    // ==================== 正常场景 ====================

    function test_SingleLetters() public view {
        assertEq(parser.romanToInt("I"), 1);
        assertEq(parser.romanToInt("V"), 5);
        assertEq(parser.romanToInt("X"), 10);
        assertEq(parser.romanToInt("L"), 50);
        assertEq(parser.romanToInt("C"), 100);
        assertEq(parser.romanToInt("D"), 500);
        assertEq(parser.romanToInt("M"), 1000);
    }

    function test_SubtractiveNotation() public view {
        assertEq(parser.romanToInt("IV"), 4);
        assertEq(parser.romanToInt("IX"), 9);
        assertEq(parser.romanToInt("XL"), 40);
        assertEq(parser.romanToInt("XC"), 90);
        assertEq(parser.romanToInt("CD"), 400);
        assertEq(parser.romanToInt("CM"), 900);
    }

    function test_LVIII() public view {
        assertEq(parser.romanToInt("LVIII"), 58);
    }

    function test_1994() public view {
        assertEq(parser.romanToInt("MCMXCIV"), 1994);
    }

    function test_MaxValue3999() public view {
        assertEq(parser.romanToInt("MMMCMXCIX"), 3999);
    }

    // ==================== 边界异常 ====================

    function test_RevertEmptyString() public {
        vm.expectRevert("Empty string");
        parser.romanToInt("");
    }

    function test_RevertInvalidCharacter() public {
        vm.expectRevert("Invalid Roman character");
        parser.romanToInt("ABC");
    }

    function test_RevertNonStandardIIII() public {
        vm.expectRevert(RomanToInteger.NonStandardRoman.selector);
        parser.romanToInt("IIII");
    }

    function test_RevertNonStandardVX() public {
        vm.expectRevert(RomanToInteger.NonStandardRoman.selector);
        parser.romanToInt("VX");
    }

    function test_RevertNonStandardIIV() public {
        vm.expectRevert(RomanToInteger.NonStandardRoman.selector);
        parser.romanToInt("IIV");
    }

    function test_RevertRepeatedLargeSymbol() public {
        vm.expectRevert(RomanToInteger.NonStandardRoman.selector);
        parser.romanToInt("MMMM");
    }

    // ==================== Fuzz ====================

    function testFuzz_StandardFormAccepted(uint16 raw) public view {
        uint256 num = bound(raw, 1, 3999);
        // 用已知标准映射构造，避免依赖外部库
        string memory roman = _toRoman(num);
        assertEq(parser.romanToInt(roman), num);
    }

    function _toRoman(uint256 num) private pure returns (string memory) {
        uint256[13] memory values = [uint256(1000), 900, 500, 400, 100, 90, 50, 40, 10, 9, 5, 4, 1];
        string[13] memory symbols = ["M", "CM", "D", "CD", "C", "XC", "L", "XL", "X", "IX", "V", "IV", "I"];
        bytes memory result;
        for (uint256 i = 0; i < values.length; i++) {
            while (num >= values[i]) {
                num -= values[i];
                result = abi.encodePacked(result, symbols[i]);
            }
        }
        return string(result);
    }
}
