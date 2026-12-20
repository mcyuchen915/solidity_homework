// SPDX-License-Identifier: MIT
pragma solidity ^0.8.34;

/**
 * @title RomanToInteger
 * @dev 实现标准罗马数字（1~3999）转整数，包含输入校验、Gas优化、非法字符过滤
 */
contract RomanToInteger {
    error NonStandardRoman();

    function romanToInt(string memory s) public pure returns (uint256) {
        bytes memory str = bytes(s);
        require(str.length > 0, "Empty string");

        uint256 total = 0;
        uint256 prev = 0;

        for (uint256 i = str.length; i > 0; i--) {
            uint256 curr = _romanValue(str[i - 1]);
            require(curr > 0, "Invalid Roman character");

            if (curr < prev) {
                total -= curr;
            } else {
                total += curr;
            }
            prev = curr;
        }

        if (total > 3999) revert NonStandardRoman();
        // 规范性校验：把结果重新编码为标准罗马数字，必须与输入完全一致
        bytes memory canonical = _intToRoman(total);
        if (keccak256(canonical) != keccak256(bytes(s))) revert NonStandardRoman();

        return total;
    }

    function _intToRoman(uint256 num) private pure returns (bytes memory) {
        uint256[13] memory values = [
            uint256(1000), 900, 500, 400, 100, 90, 50, 40, 10, 9, 5, 4, 1
        ];
        string[13] memory symbols = [
            "M", "CM", "D", "CD", "C", "XC", "L", "XL", "X", "IX", "V", "IV", "I"
        ];
        bytes memory result;
        for (uint256 i = 0; i < values.length; i++) {
            while (num >= values[i]) {
                num -= values[i];
                result = abi.encodePacked(result, symbols[i]);
            }
        }
        return result;
    }

    function _romanValue(bytes1 c) internal pure returns (uint256) {
        if (c == "I") return 1;
        if (c == "V") return 5;
        if (c == "X") return 10;
        if (c == "L") return 50;
        if (c == "C") return 100;
        if (c == "D") return 500;
        if (c == "M") return 1000;
        return 0;
    }
}
