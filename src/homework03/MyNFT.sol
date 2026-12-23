// SPDX-License-Identifier: MIT
pragma solidity 0.8.34;

import "@openzeppelin/contracts/token/ERC721/ERC721.sol";

contract MyNFT is ERC721 {
    address private _owner;
    modifier onlyOwner() {
        require(msg.sender == _owner, "not owner");
        _;
    }

    constructor() ERC721("MyNFT", "MNFT") {
        _safeMint(msg.sender, 1);
        _owner = msg.sender;
    }

    function mint(address to, uint256 id) external onlyOwner {
        _safeMint(to, id);
    }

    // owner 把 token 2 `mint` 给 `BIDDER1` 后，`BIDDER1` 调 `burn(2)` 被 `onlyOwner` 拦下（`holder burn(2) ok?: no`）；
    // 两条 require 叠加后实际语义退化为"owner 只能烧自己手里的 token"
    // function burn(uint256 id) external onlyOwner {
    //     require(msg.sender == ownerOf(id), "not owner");
    //     _burn(id);
    // }
    // 修改，去掉onlyOwner
    function burn(uint256 id) external {
        require(msg.sender == ownerOf(id), "not owner");
        _burn(id);
    }
}
