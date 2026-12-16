// SPDX-License-Identifier: MIT
pragma solidity ^0.8.34;
// 反转字符串 (Reverse String)
// 题目描述：反转一个字符串。输入 "abcde"，输出 "edcba"

contract ReverseString {
    // 反转字符串
    function reverse(string memory input) public pure  returns (string memory resereStr) {
        bytes memory strBytes = bytes(input);
       
        uint len = strBytes.length;
        if (len == 0) {
            return "";            
        }
        // 存储反转结果字符串
        bytes memory resultReversedStr = new bytes(len);

        for (uint i = 0; i < len; i++) {
            resultReversedStr[i] = strBytes[len - 1 - i];
        }

        return string(resultReversedStr);
    }

    
}