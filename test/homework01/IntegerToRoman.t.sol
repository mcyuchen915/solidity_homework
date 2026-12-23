// SPDX-License-Identifier: MIT
pragma solidity ^0.8.34;

import {Test} from "forge-std/Test.sol";
import {IntegerToRoman} from "src/homework01/IntegerToRoman.sol";
import {RomanToInteger} from "src/homework01/RomanToInteger.sol";

contract IntegerToRomanTest is Test {
    IntegerToRoman private converter;
    RomanToInteger private parser;

    function setUp() public {
        converter = new IntegerToRoman();
        parser = new RomanToInteger();
    }

    // ==================== 正常场景 ====================

    function test_One() public view {
        assertEq(converter.intToRoman(1), "I");
    }

    function test_FourAndNine() public view {
        assertEq(converter.intToRoman(4), "IV");
        assertEq(converter.intToRoman(9), "IX");
    }

    function test_Tens() public view {
        assertEq(converter.intToRoman(40), "XL");
        assertEq(converter.intToRoman(90), "XC");
    }

    function test_FiftyEight() public view {
        assertEq(converter.intToRoman(58), "LVIII");
    }

    function test_1994() public view {
        assertEq(converter.intToRoman(1994), "MCMXCIV");
    }

    function test_MaxValue3999() public view {
        assertEq(converter.intToRoman(3999), "MMMCMXCIX");
    }

    // ==================== 边界异常 ====================

    function test_RevertZero() public {
        vm.expectRevert("Number out of range");
        converter.intToRoman(0);
    }

    function test_RevertAbove3999() public {
        vm.expectRevert("Number out of range");
        converter.intToRoman(4000);
    }

    function test_RevertMaxUint() public {
        vm.expectRevert("Number out of range");
        converter.intToRoman(type(uint256).max);
    }

    // ==================== Fuzz：与 RomanToInteger 互逆 ====================

    function testFuzz_RoundTrip(uint16 raw) public view {
        uint256 num = bound(raw, 1, 3999);
        string memory roman = converter.intToRoman(num);
        assertEq(parser.romanToInt(roman), num);
    }
}
