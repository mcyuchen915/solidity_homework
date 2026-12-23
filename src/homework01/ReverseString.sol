// SPDX-License-Identifier: MIT
pragma solidity ^0.8.34;

// 反转字符串 (Reverse String)
// 题目描述：反转一个字符串。输入 "abcde"，输出 "edcba"
// 支持ASCII和UTF-8
contract ReverseString {
    /// @dev 按 Unicode 码点反转字符串，保留每个码点自身的 UTF-8 字节顺序
    function reverse(string memory input) public pure returns (string memory) {
        bytes memory strBytes = bytes(input);
        uint256 len = strBytes.length;
        if (len == 0) {
            return "";
        }

        bytes memory result = new bytes(len);
        uint256 i = 0;
        while (i < len) {
            uint256 charLen = _utf8CharLength(strBytes, i);
            uint256 dest = len - i - charLen;
            for (uint256 j = 0; j < charLen; j++) {
                result[dest + j] = strBytes[i + j];
            }
            i += charLen;
        }

        return string(result);
    }

    /// @dev 返回从 i 开始的一个合法 UTF-8 码点所占字节数；非法字节按单字节处理
    function _utf8CharLength(bytes memory data, uint256 i) private pure returns (uint256) {
        uint8 first = uint8(data[i]);
        if (first < 0x80) {
            return 1;
        }

        uint256 charLen;
        if (first >= 0xC2 && first <= 0xDF) {
            charLen = 2;
        } else if (first >= 0xE0 && first <= 0xEF) {
            charLen = 3;
        } else if (first >= 0xF0 && first <= 0xF4) {
            charLen = 4;
        } else {
            // 续字节、C0/C1 过长编码以及 F5~FF 都不是合法首字节
            return 1;
        }

        if (i + charLen > data.length) {
            return 1;
        }
        for (uint256 j = 1; j < charLen; j++) {
            uint8 next = uint8(data[i + j]);
            if (next < 0x80 || next > 0xBF) {
                return 1;
            }
        }

        uint8 second = uint8(data[i + 1]);
        // 排除过长编码和 UTF-16 代理项区，保证按码点切分
        if (
            (first == 0xE0 && second < 0xA0) || (first == 0xED && second >= 0xA0) || (first == 0xF0 && second < 0x90)
                || (first == 0xF4 && second > 0x8F)
        ) {
            return 1;
        }

        return charLen;
    }
}
