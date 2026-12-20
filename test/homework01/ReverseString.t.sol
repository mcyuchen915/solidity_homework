// SPDX-License-Identifier: MIT
pragma solidity ^0.8.34;

import {Test} from "forge-std/Test.sol";
import {ReverseString} from "src/homework01/ReverseString.sol";

contract ReverseStringTest is Test {
    ReverseString private reverser;

    function setUp() public {
        reverser = new ReverseString();
    }

    // ==================== ASCII 正常场景 ====================

    function test_BasicExample() public view {
        assertEq(reverser.reverse("abcde"), "edcba");
    }

    function test_SingleCharacter() public view {
        assertEq(reverser.reverse("a"), "a");
    }

    function test_EvenLength() public view {
        assertEq(reverser.reverse("abcd"), "dcba");
    }

    function test_WithSpaces() public view {
        assertEq(reverser.reverse("hello world"), "dlrow olleh");
    }

    function test_WithDigitsAndSymbols() public view {
        assertEq(reverser.reverse("a1!b2@"), "@2b!1a");
    }

    // ==================== UTF-8 正常场景 ====================

    function test_ChineseCharacters() public view {
        // "你好" -> "好你"（各 3 字节）
        assertEq(reverser.reverse(unicode"你好"), unicode"好你");
    }

    function test_SingleChineseCharacter() public view {
        assertEq(reverser.reverse(unicode"你"), unicode"你");
    }

    function test_TwoByteCharacters() public view {
        // "é" 为 2 字节 (C3 A9)
        assertEq(reverser.reverse(unicode"café"), unicode"éfac");
    }

    function test_FourByteEmoji() public view {
        // Emoji 为 4 字节
        assertEq(reverser.reverse(unicode"😀😁"), unicode"😁😀");
    }

    function test_MixedAsciiChineseEmoji() public view {
        // a(1) + 你(3) + 😀(4) + b(1)
        assertEq(reverser.reverse(unicode"a你😀b"), unicode"b😀你a");
    }

    function test_MixedChineseWithSpaces() public view {
        assertEq(reverser.reverse(unicode"hello世界"), unicode"界世olleh");
    }

    function test_Utf8Palindrome() public view {
        // 回文反转后不变
        assertEq(reverser.reverse(unicode"上海自来水来自海上"), unicode"上海自来水来自海上");
    }

    // ==================== 边界 ====================

    function test_EmptyString() public view {
        assertEq(reverser.reverse(""), "");
    }

    function test_AsciiPalindrome() public view {
        assertEq(reverser.reverse("level"), "level");
    }

    function test_ByteLengthPreserved() public view {
        assertEq(bytes(reverser.reverse(unicode"你好😀abc")).length, bytes(unicode"你好😀abc").length);
    }

    // ==================== 非法/畸形 UTF-8（按单字节降级处理） ====================

    /// @dev 非法首字节 0xC0（不在任何合法首字节区间）按单字节处理
    function test_InvalidLeadByteC0() public view {
        string memory input = string(bytes.concat(bytes1(0xc0)));
        assertEq(reverser.reverse(input), input);
    }

    /// @dev 非法首字节 0xFF（F5~FF 区间）按单字节处理
    function test_InvalidLeadByteFF() public view {
        string memory input = string(bytes.concat(bytes1(0xff)));
        assertEq(reverser.reverse(input), input);
    }

    /// @dev 续字节 0x80 作为首字节按单字节处理
    function test_ContinuationByteAsLead() public view {
        string memory input = string(bytes.concat(bytes1(0x80)));
        assertEq(reverser.reverse(input), input);
    }

    /// @dev 截断的 2 字节码点（首字节后缺少续字节）
    function test_TruncatedTwoByteSequence() public view {
        string memory input = string(bytes.concat(bytes1(0xc2)));
        assertEq(reverser.reverse(input), input);
    }

    /// @dev 非法续字节（0x20 不在 0x80~0xBF）
    function test_InvalidContinuationByte() public view {
        string memory input = string(bytes.concat(bytes1(0xc2), bytes1(0x20)));
        assertEq(reverser.reverse(input), string(bytes.concat(bytes1(0x20), bytes1(0xc2))));
    }

    /// @dev 过长编码 0xE0 0x80 0x80（E0 后续字节应为 A0~BF）
    function test_OverlongEncodingE0() public view {
        string memory input = string(bytes.concat(bytes1(0xe0), bytes1(0x80), bytes1(0x80)));
        assertEq(reverser.reverse(input), string(bytes.concat(bytes1(0x80), bytes1(0x80), bytes1(0xe0))));
    }

    // ==================== Fuzz ====================

    /// @dev 反转不改变字节长度（对任意字节序列成立）
    function testFuzz_ByteLengthPreserved(string memory input) public view {
        assertEq(bytes(reverser.reverse(input)).length, bytes(input).length);
    }

    /// @dev 从有效 UTF-8 字符集中组合，验证码点级反转正确性
    function testFuzz_ValidUtf8RoundTrip(uint256 seed) public view {
        string[8] memory chars = [
            "a",
            "Z",
            "9",
            "!",
            unicode"你",
            unicode"好",
            unicode"é",
            unicode"😀"
        ];
        uint256 count = (seed % 12) + 1;

        bytes memory input;
        for (uint256 i = 0; i < count; i++) {
            uint256 idx = uint256(keccak256(abi.encodePacked(seed, i))) % chars.length;
            input = abi.encodePacked(input, chars[idx]);
        }

        string memory original = string(input);
        assertEq(reverser.reverse(reverser.reverse(original)), original);
        assertEq(bytes(reverser.reverse(original)).length, bytes(original).length);
    }
}