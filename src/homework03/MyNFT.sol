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

    function burn(uint256 id) external onlyOwner {
        require(msg.sender == ownerOf(id), "not owner");
        _burn(id);
    }
}
