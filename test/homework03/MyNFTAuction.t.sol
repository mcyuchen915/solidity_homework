// SPDX-License-Identifier: MIT
pragma solidity 0.8.34;

import {Test} from "forge-std/Test.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {IERC721Receiver} from "@openzeppelin/contracts/token/ERC721/IERC721Receiver.sol";
import {Initializable} from "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";
import {TransparentUpgradeableProxy} from "@openzeppelin/contracts/proxy/transparent/TransparentUpgradeableProxy.sol";
import {AggregatorV3Interface} from "@chainlink/contracts/src/v0.8/shared/interfaces/AggregatorV3Interface.sol";

import {MyNFTAuction} from "src/homework03/MyNFTAuction.sol";
import {MyNFTAuctionV2} from "src/homework03/MyNFTAuctionV2.sol";
import {MyNFT} from "src/homework03/MyNFT.sol";

/// @dev 与 MyNFTAuction.Auction 的字段顺序和类型完全一致，用于 abi.decode 读取，避免元组解构 stack too deep
struct AuctionView {
    bool end;
    address nft;
    uint256 nftId;
    address payable seller;
    uint256 startingTime;
    address highestBidder;
    uint256 startingPriceInDollar;
    uint256 duration;
    address paymentToken;
    uint256 highestBid;
    uint256 highestBidMethod;
    uint256 highestBidInDollar;
    uint256 ethOrTokenUsdPrice;
    uint8 ethOrTokenUsdPriceDecimals;
}

/// @dev 测试用 ERC20，6 位精度模拟 USDC
contract MockERC20 is ERC20 {
    constructor() ERC20("Mock USDC", "mUSDC") {}

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }

    function decimals() public pure override returns (uint8) {
        return 6;
    }
}

contract MyNFTAuctionTest is Test {
    using Math for uint256;

    MyNFTAuctionV2 private auction;
    MyNFT private nft;
    MockERC20 private usdc;

    // 代理管理员与业务管理员分开，避免 TransparentProxy 管理员无法调用业务函数
    address private constant PROXY_ADMIN = address(0x1);
    address private constant ADMIN = address(0xf39Fd6e51aad88F6F4ce6aB8827279cffFb92266);
    address private constant SELLER = address(0x70997970C51812dc3A010C7d01b50e0d17dc79C8);
    address private constant BIDDER1 = address(0x23618e81E3f5cdF7f54C3d65f7FBc0aBf5B21E8f);
    address private constant BIDDER2 = address(0x90F79bf6EB2c4f870365E785982E1f101E93b906);
    address private constant FEE_RECIPIENT = address(0xBEEF);

    address private constant ETH_USD_FEED = 0x694AA1769357215DE4FAC081bf1f309aDC325306;
    address private constant USDC_USD_FEED = 0xA2F78ab2355fe2f984D808B5CeE7FD0A93D5270E;
    // start() 白名单限定的 Sepolia USDC 地址
    address private constant USDC = 0x1c7D4B196Cb0C7B01d743Fbc6116a902379C7238;

    int256 private constant ETH_PRICE = 2000e8; // 2000 USD, 8 decimals
    int256 private constant USDC_PRICE = 1e8; // 1 USD, 8 decimals

    uint256 private constant START_PRICE = 10e8; // 10 USD (8 decimals)
    uint256 private constant DURATION = 3600;
    uint256 private constant DEFAULT_FEE_BPS = 500; // 5%

    function setUp() public {
        _mockFeed(ETH_USD_FEED, ETH_PRICE);
        _mockFeed(USDC_USD_FEED, USDC_PRICE);

        // 在 start() 白名单地址上部署测试 ERC20 运行时代码，使代币出价与结算可本地执行
        vm.etch(USDC, type(MockERC20).runtimeCode);
        usdc = MockERC20(USDC);
        auction = _deployProxyV2();

        // 真实 TransparentUpgradeableProxy 通过 delegatecall 命中实现合约的 onERC721Received，
        // 无需 mock 回调即可让 start() 中的 safeTransferFrom 成功。
        // V2 必须在代理上执行 reinitializer(2)，否则 feeRecipient 为零地址
        vm.prank(ADMIN);
        auction.initializeV2(DEFAULT_FEE_BPS);
        vm.prank(ADMIN);
        auction.setFeeRecipient(FEE_RECIPIENT);

        // 由 ADMIN 部署 NFT，使 token 1 归属于 ADMIN（start 校验 msg.sender 为 owner）
        vm.prank(ADMIN);
        nft = new MyNFT();

        vm.deal(ADMIN, 100 ether);
        vm.deal(SELLER, 100 ether);
        vm.deal(BIDDER1, 100 ether);
        vm.deal(BIDDER2, 100 ether);
        vm.deal(FEE_RECIPIENT, 0);
        usdc.mint(BIDDER1, 1_000_000e6);
        usdc.mint(BIDDER2, 1_000_000e6);
    }

    // ==================== 辅助函数 ====================

    function _deployProxyV2() private returns (MyNFTAuctionV2) {
        MyNFTAuctionV2 impl = new MyNFTAuctionV2();
        bytes memory initData = abi.encodeCall(MyNFTAuction.initialize, (ADMIN));
        TransparentUpgradeableProxy proxy = new TransparentUpgradeableProxy(address(impl), PROXY_ADMIN, initData);
        return MyNFTAuctionV2(address(proxy));
    }

    function _mockFeed(address feed, int256 answer) private {
        _mockFeedWithUpdatedAt(feed, answer, block.timestamp);
    }

    function _mockFeedWithUpdatedAt(address feed, int256 answer, uint256 updatedAt) private {
        vm.mockCall(
            feed,
            abi.encodeWithSelector(AggregatorV3Interface.latestRoundData.selector),
            abi.encode(uint80(1), answer, uint256(block.timestamp), updatedAt, uint80(1))
        );
        vm.mockCall(feed, abi.encodeWithSelector(AggregatorV3Interface.decimals.selector), abi.encode(uint8(8)));
    }

    function _startAuction(address paymentToken) private returns (uint256 id) {
        vm.prank(ADMIN);
        nft.approve(address(auction), 1);
        vm.prank(ADMIN);
        auction.start(ADMIN, 1, address(nft), START_PRICE, DURATION, paymentToken);
        // start 改为先自增后存储，首个拍卖 ID 为 1，auctionId() 即刚创建的 ID
        id = auction.auctionId();
    }

    /// @dev 用新的 tokenId 发起另一场拍卖，用于多场拍卖的手续费累加/档位边界测试
    function _startNewNftAuction(uint256 nftId) private returns (uint256 id) {
        vm.prank(ADMIN);
        nft.mint(ADMIN, nftId);
        vm.prank(ADMIN);
        nft.approve(address(auction), nftId);
        vm.prank(ADMIN);
        auction.start(ADMIN, nftId, address(nft), START_PRICE, DURATION, address(usdc));
        id = auction.auctionId();
    }

    function _getAuction(uint256 id) private view returns (AuctionView memory) {
        bytes memory data = auction.getAuctionBytes(id);
        return abi.decode(data, (AuctionView));
    }

    function _settle(uint256 id) private {
        vm.warp(block.timestamp + DURATION + 1);
        vm.prank(ADMIN); // endBidding 已加 onlyAdmin
        auction.endBidding(id);
    }

    function _settleAndSettleSeller(uint256 id) private {
        _settle(id);
        vm.prank(ADMIN);
        auction.withdraw(id);
    }

    /// @dev 与合约换算路径一致：USD(8) -> bps 手续费(USD) -> 按当前 ETH 价格折回 wei
    function _expectedFee(uint256 bidWei, uint256 bps) private pure returns (uint256) {
        uint256 usdValue = bidWei.mulDiv(uint256(ETH_PRICE), 1e18);
        uint256 feeUsd = usdValue.mulDiv(bps, 10000);
        return feeUsd.mulDiv(1e18, uint256(ETH_PRICE));
    }

    /// @dev 与合约 _usdToToken 一致：token 6 位、价格 1e8(8 位)、USD 8 位
    function _expectedTokenFee(uint256 bidAmount, uint256 bps) private pure returns (uint256) {
        uint256 usdValue = bidAmount.mulDiv(uint256(USDC_PRICE), 1e6);
        uint256 feeUsd = usdValue.mulDiv(bps, 10000);
        return feeUsd.mulDiv(1e6, uint256(USDC_PRICE));
    }

    function _oneTier(uint256 maxUsdValue, uint256 bps) private pure returns (MyNFTAuctionV2.FeeTier[] memory tiers) {
        tiers = new MyNFTAuctionV2.FeeTier[](1);
        tiers[0] = MyNFTAuctionV2.FeeTier(maxUsdValue, bps);
    }

    // ==================== 版本与初始化 ====================

    function test_getVersion() public view {
        assertEq(auction.getVersion(), "MyNFTAuctionV2");
    }

    function test_getPriceInDollarAndDecimals() public view {
        (uint256 ethPrice, uint8 ethDecimals) = auction.getPriceInDollarAndDecimals(1);
        (uint256 usdcPrice, uint8 usdcDecimals) = auction.getPriceInDollarAndDecimals(2);

        assertEq(ethPrice, uint256(ETH_PRICE));
        assertEq(ethDecimals, 8);
        assertEq(usdcPrice, uint256(USDC_PRICE));
        assertEq(usdcDecimals, 8);
    }

    function test_getPriceRevertFutureUpdatedAt() public {
        vm.warp(10_000);
        // updatedAt 晚于区块时间，防止时钟偏移导致算术下溢
        _mockFeedWithUpdatedAt(ETH_USD_FEED, ETH_PRICE, block.timestamp + 1);
        vm.expectRevert("invalid updatedAt");
        auction.getPriceInDollarAndDecimals(1);
    }

    function test_getPriceRevertIncompleteRound() public {
        vm.mockCall(
            USDC_USD_FEED,
            abi.encodeWithSelector(AggregatorV3Interface.latestRoundData.selector),
            abi.encode(uint80(0), USDC_PRICE, uint256(block.timestamp), uint256(block.timestamp), uint80(0))
        );
        vm.expectRevert("incomplete round");
        auction.getPriceInDollarAndDecimals(2);
    }

    function test_initializeOnlyOnce() public {
        vm.prank(ADMIN);
        vm.expectRevert(Initializable.InvalidInitialization.selector);
        auction.initialize(ADMIN);
    }

    function test_initializeV2SetsFeeRecipient() public {
        MyNFTAuctionV2 fresh = _deployProxyV2();
        vm.prank(ADMIN);
        fresh.initializeV2(DEFAULT_FEE_BPS);
        // initializeV2 的 msg.sender 即默认手续费接收地址
        assertEq(fresh.getFeeRecipient(), ADMIN);
        assertEq(fresh.fallbackFeeBps(), DEFAULT_FEE_BPS);
        // setUp 中已改设为独立接收地址
        assertEq(auction.getFeeRecipient(), FEE_RECIPIENT);
    }

    function test_initializeV2OnlyOnce() public {
        vm.prank(ADMIN);
        vm.expectRevert(Initializable.InvalidInitialization.selector);
        auction.initializeV2(300);
    }

    function test_initializeV2RejectsInvalidFeeBps() public {
        MyNFTAuctionV2 fresh = _deployProxyV2();

        vm.prank(ADMIN);
        vm.expectRevert("feeBps too high");
        fresh.initializeV2(0);

        MyNFTAuctionV2 another = _deployProxyV2();
        vm.prank(ADMIN);
        vm.expectRevert("feeBps too high");
        another.initializeV2(1001);
    }

    // ==================== start 权限与校验 ====================

    function test_startOnlyAdmin() public {
        vm.prank(SELLER);
        vm.expectRevert("not admin");
        auction.start(ADMIN, 1, address(nft), START_PRICE, DURATION, address(usdc));
    }

    function test_startIncrementsAuctionId() public {
        uint256 id1 = _startAuction(address(usdc));
        assertEq(id1, 1);
        assertEq(auction.auctionId(), 1);

        vm.prank(ADMIN);
        nft.mint(ADMIN, 2);
        vm.prank(ADMIN);
        nft.approve(address(auction), 2);
        vm.prank(ADMIN);
        auction.start(ADMIN, 2, address(nft), START_PRICE, DURATION, address(usdc));
        assertEq(auction.auctionId(), 2);
    }

    function test_startEmitsStartBidAndEscrowsNft() public {
        vm.prank(ADMIN);
        nft.approve(address(auction), 1);
        vm.expectEmit();
        emit MyNFTAuction.StartBid(1);
        vm.prank(ADMIN);
        auction.start(ADMIN, 1, address(nft), START_PRICE, DURATION, address(usdc));

        assertEq(nft.ownerOf(1), address(auction));
        AuctionView memory a = _getAuction(1);
        assertEq(a.seller, ADMIN);
        assertEq(a.startingPriceInDollar, START_PRICE);
        assertEq(a.duration, DURATION);
        assertFalse(a.end);
    }

    function test_startRevertInvalidDuration() public {
        vm.prank(ADMIN);
        vm.expectRevert("duration not lt 1 min");
        auction.start(ADMIN, 1, address(nft), START_PRICE, 59, address(usdc));
    }

    function test_startAcceptsMinimumDuration() public {
        vm.prank(ADMIN);
        nft.approve(address(auction), 1);
        vm.prank(ADMIN);
        auction.start(ADMIN, 1, address(nft), START_PRICE, 60, address(usdc));
        assertEq(_getAuction(1).duration, 60);
    }

    function test_startRevertZeroAddresses() public {
        vm.prank(ADMIN);
        vm.expectRevert("invalid seller");
        auction.start(address(0), 1, address(nft), START_PRICE, DURATION, address(usdc));

        vm.prank(ADMIN);
        vm.expectRevert("Invalid NFT contract");
        auction.start(ADMIN, 1, address(0), START_PRICE, DURATION, address(usdc));

        vm.prank(ADMIN);
        vm.expectRevert("invalid payment token");
        auction.start(ADMIN, 1, address(nft), START_PRICE, DURATION, address(0));
    }

    /// @dev admin 代第三方挂单：seller 为 NFT 所有者且已授权，NFT 从 seller 托管
    function test_startByAdminForThirdPartySeller() public {
        vm.prank(ADMIN);
        nft.transferFrom(ADMIN, SELLER, 1);
        vm.prank(SELLER);
        nft.approve(address(auction), 1);

        vm.prank(ADMIN);
        auction.start(SELLER, 1, address(nft), START_PRICE, DURATION, address(usdc));

        AuctionView memory a = _getAuction(1);
        assertEq(a.seller, SELLER);
        assertEq(nft.ownerOf(1), address(auction));
    }

    /// @dev seller 与 NFT 所有者不一致时拒绝
    function test_startRevertSellerNotOwner() public {
        vm.prank(ADMIN);
        nft.transferFrom(ADMIN, SELLER, 1);
        vm.prank(SELLER);
        nft.approve(address(auction), 1);

        vm.prank(ADMIN);
        vm.expectRevert("Not the owner");
        auction.start(ADMIN, 1, address(nft), START_PRICE, DURATION, address(usdc));
    }

    /// @dev seller 是所有者但未授权时拒绝
    function test_startRevertSellerNotApproved() public {
        vm.prank(ADMIN);
        nft.transferFrom(ADMIN, SELLER, 1);

        vm.prank(ADMIN);
        vm.expectRevert("Marketplace not approved");
        auction.start(SELLER, 1, address(nft), START_PRICE, DURATION, address(usdc));
    }

    function test_startRevertNotOwner() public {
        vm.prank(ADMIN);
        nft.transferFrom(ADMIN, SELLER, 1);
        vm.prank(ADMIN);
        vm.expectRevert("Not the owner");
        auction.start(ADMIN, 1, address(nft), START_PRICE, DURATION, address(usdc));
    }

    function test_startRevertNotApproved() public {
        vm.prank(ADMIN);
        vm.expectRevert("Marketplace not approved");
        auction.start(ADMIN, 1, address(nft), START_PRICE, DURATION, address(usdc));
    }

    /// @dev 真实回调：清空所有 mock 后，代理 delegatecall 到实现的 onERC721Received 返回魔法值，
    ///      且 start() 中的 safeTransferFrom 顺利完成 NFT 托管
    function test_onERC721ReceivedRealCallbackEnablesStart() public {
        vm.clearMockedCalls();
        assertEq(auction.onERC721Received(ADMIN, SELLER, 1, hex""), IERC721Receiver.onERC721Received.selector);

        uint256 id = _startAuction(address(usdc));
        assertEq(nft.ownerOf(1), address(auction));
        assertEq(_getAuction(id).seller, ADMIN);
    }

    // ==================== cancel ====================

    function test_cancelOnlyAdmin() public {
        uint256 id = _startAuction(address(usdc));
        vm.prank(SELLER);
        vm.expectRevert("not admin");
        auction.cancel(id);
    }

    function test_cancelNoBids() public {
        uint256 id = _startAuction(address(usdc));
        vm.expectEmit();
        emit MyNFTAuction.EndBid(id, address(0), 0);
        vm.prank(ADMIN);
        auction.cancel(id);
        assertTrue(_getAuction(id).end);
        // 取消后 NFT 归还卖家
        assertEq(nft.ownerOf(1), ADMIN);
    }

    function test_cancelRevertWithBids() public {
        uint256 id = _startAuction(address(usdc));
        vm.prank(BIDDER1);
        auction.bid{value: 1 ether}(id, 1 ether);

        vm.prank(ADMIN);
        vm.expectRevert("auction has bids");
        auction.cancel(id);
    }

    function test_cancelRevertAfterEnd() public {
        uint256 id = _startAuction(address(usdc));
        _settle(id);
        vm.prank(ADMIN);
        vm.expectRevert("auction ended");
        auction.cancel(id);
    }

    function test_cancelRevertNotStarted() public {
        vm.prank(ADMIN);
        vm.expectRevert("auction not started");
        auction.cancel(999);
    }

    // ==================== bid 校验 ====================

    function test_bidRevertAuctionNotStarted() public {
        vm.prank(BIDDER1);
        vm.expectRevert("auction not started");
        auction.bid{value: 1 ether}(0, 1 ether);
    }

    function test_bidRevertAmountMismatch() public {
        uint256 id = _startAuction(address(usdc));
        vm.prank(BIDDER1);
        vm.expectRevert("amount mismatch eth");
        auction.bid{value: 1 ether}(id, 2 ether);
    }

    function test_bidRevertBelowStartingPrice() public {
        uint256 id = _startAuction(address(usdc));
        vm.prank(BIDDER1);
        vm.expectRevert("below starting price");
        auction.bid{value: 1}(id, 1);
    }

    function test_bidRevertAfterDuration() public {
        uint256 id = _startAuction(address(usdc));
        vm.warp(block.timestamp + DURATION + 1);
        vm.prank(BIDDER1);
        vm.expectRevert("auction ended");
        auction.bid{value: 1 ether}(id, 1 ether);
    }

    function test_bidRevertAfterCancel() public {
        uint256 id = _startAuction(address(usdc));
        vm.prank(ADMIN);
        auction.cancel(id);
        vm.prank(BIDDER1);
        vm.expectRevert("auction ended");
        auction.bid{value: 1 ether}(id, 1 ether);
    }

    function test_bidRevertBelowHighestBid() public {
        uint256 id = _startAuction(address(usdc));
        vm.prank(BIDDER1);
        auction.bid{value: 2 ether}(id, 2 ether);
        vm.prank(BIDDER2);
        vm.expectRevert("below highest bid");
        auction.bid{value: 1 ether}(id, 1 ether);
    }

    function test_bidRevertTokenWithoutAllowance() public {
        uint256 id = _startAuction(address(usdc));
        vm.prank(BIDDER1);
        vm.expectRevert("bid amount too low");
        auction.bid(id, 100e6);
    }

    function test_tokenBidSuccess() public {
        uint256 id = _startAuction(address(usdc));
        vm.prank(BIDDER1);
        usdc.approve(address(auction), 100e6);
        vm.prank(BIDDER1);
        auction.bid(id, 100e6);

        AuctionView memory a = _getAuction(id);
        assertEq(a.highestBidder, BIDDER1);
        assertEq(a.highestBid, 100e6);
        assertEq(a.highestBidMethod, 2);
        assertEq(a.highestBidInDollar, 100e8); // 100 USDC = 100 USD
        assertEq(a.ethOrTokenUsdPrice, uint256(USDC_PRICE));
        assertEq(usdc.balanceOf(address(auction)), 100e6);
        assertEq(usdc.balanceOf(BIDDER1), 1_000_000e6 - 100e6);
    }

    function test_tokenBidRevertBelowStartingPrice() public {
        uint256 id = _startAuction(address(usdc));
        vm.prank(BIDDER1);
        usdc.approve(address(auction), 5e6);
        vm.prank(BIDDER1);
        vm.expectRevert("below starting price");
        auction.bid(id, 5e6); // 5 USD < 10 USD 起拍价
        assertEq(usdc.balanceOf(address(auction)), 0);
    }

    function test_tokenBidOutbidByEth() public {
        uint256 id = _startAuction(address(usdc));
        vm.prank(BIDDER1);
        usdc.approve(address(auction), 100e6);
        vm.prank(BIDDER1);
        auction.bid(id, 100e6); // 100 USD

        vm.prank(BIDDER2);
        auction.bid{value: 0.1 ether}(id, 0.1 ether); // 200 USD

        AuctionView memory a = _getAuction(id);
        assertEq(a.highestBidder, BIDDER2);
        assertEq(a.highestBidMethod, 1);
        // BIDDER1 原用 token 出价 100e6，被超越后记入 tokenBids 以便按 token 退款
        assertEq(auction.tokenBids(id, BIDDER1), 100e6);
        assertEq(auction.ethBids(id, BIDDER1), 0);
    }

    function test_ethBidOutbidByToken() public {
        uint256 id = _startAuction(address(usdc));
        vm.prank(BIDDER1);
        auction.bid{value: 0.05 ether}(id, 0.05 ether); // 100 USD

        vm.prank(BIDDER2);
        usdc.approve(address(auction), 200e6);
        vm.prank(BIDDER2);
        auction.bid(id, 200e6); // 200 USD

        AuctionView memory a = _getAuction(id);
        assertEq(a.highestBidder, BIDDER2);
        assertEq(a.highestBidMethod, 2);
        // BIDDER1 原用 ETH 出价 0.05 ether，被超越后记入 bids 以便按 ETH 退款
        assertEq(auction.ethBids(id, BIDDER1), 0.05 ether);
        assertEq(auction.tokenBids(id, BIDDER1), 0);
    }

    function test_tokenBidRevertBelowHighest() public {
        uint256 id = _startAuction(address(usdc));
        vm.prank(BIDDER1);
        usdc.approve(address(auction), 100e6);
        vm.prank(BIDDER1);
        auction.bid(id, 100e6);

        vm.prank(BIDDER2);
        usdc.approve(address(auction), 50e6);
        vm.prank(BIDDER2);
        vm.expectRevert("below highest bid");
        auction.bid(id, 50e6);
    }

    function test_bidRevertSeller() public {
        uint256 id = _startAuction(address(usdc));
        vm.prank(ADMIN); // 卖家即 ADMIN
        vm.expectRevert("seller cannot bid");
        auction.bid{value: 1 ether}(id, 1 ether);
    }

    function test_bidRevertHighestBidderBiddingAgain() public {
        uint256 id = _startAuction(address(usdc));
        vm.prank(BIDDER1);
        auction.bid{value: 1 ether}(id, 1 ether);

        vm.prank(BIDDER1);
        vm.expectRevert("already highest bidder");
        auction.bid{value: 2 ether}(id, 2 ether);

        // 状态未被改动
        AuctionView memory a = _getAuction(id);
        assertEq(a.highestBidder, BIDDER1);
        assertEq(a.highestBid, 1 ether);
    }

    function test_bidEmitsBidEventForEth() public {
        uint256 id = _startAuction(address(usdc));
        vm.expectEmit();
        emit MyNFTAuction.Bid(BIDDER1, 1 ether, 1);
        vm.prank(BIDDER1);
        auction.bid{value: 1 ether}(id, 1 ether);
    }

    function test_bidResult() public {
        uint256 id = _startAuction(address(usdc));

        vm.prank(BIDDER1);
        auction.bid{value: 2 ether}(id, 2 ether);
        vm.prank(BIDDER2);
        auction.bid{value: 3 ether}(id, 3 ether);
        vm.prank(BIDDER1);
        auction.bid{value: 4 ether}(id, 4 ether);

        AuctionView memory a = _getAuction(id);
        assertEq(a.highestBidder, BIDDER1);
        assertEq(a.highestBid, 4 ether);
        assertEq(a.highestBidMethod, 1);
        assertEq(a.highestBidInDollar, 8000e8);
    }

    function test_bidRefundTracking() public {
        uint256 id = _startAuction(address(usdc));

        vm.prank(BIDDER1);
        auction.bid{value: 2 ether}(id, 2 ether);
        vm.prank(BIDDER2);
        auction.bid{value: 3 ether}(id, 3 ether);
        vm.prank(BIDDER1);
        auction.bid{value: 4 ether}(id, 4 ether);

        // 被超越者登记的是其自己的原出价：BIDDER1 被超越时为 2 ETH，BIDDER2 被超越时为 3 ETH
        assertEq(auction.ethBids(id, BIDDER1), 2 ether);
        assertEq(auction.ethBids(id, BIDDER2), 3 ether);
        assertEq(auction.tokenBids(id, BIDDER1), 0);
    }

    // ==================== endBidding ====================

    function test_endBiddingRevertBeforeDuration() public {
        uint256 id = _startAuction(address(usdc));
        vm.prank(ADMIN);
        vm.expectRevert("Auction not ended");
        auction.endBidding(id);
    }

    function test_endBiddingTransfersNftToHighestBidder() public {
        uint256 id = _startAuction(address(usdc));
        vm.prank(BIDDER1);
        auction.bid{value: 1 ether}(id, 1 ether);

        vm.warp(block.timestamp + DURATION + 1);
        vm.expectEmit(true, true, false, true);
        emit MyNFTAuction.EndBid(id, BIDDER1, 1 ether);
        vm.prank(ADMIN);
        auction.endBidding(id);
        assertTrue(_getAuction(id).end);
        assertEq(nft.ownerOf(1), BIDDER1);
    }

    function test_endBiddingWithoutBidsKeepsNft() public {
        uint256 id = _startAuction(address(usdc));
        vm.warp(block.timestamp + DURATION + 1);
        vm.expectEmit(true, true, false, true);
        emit MyNFTAuction.EndBid(id, address(0), 0);
        vm.prank(ADMIN);
        auction.endBidding(id);

        assertTrue(_getAuction(id).end);
        assertEq(_getAuction(id).highestBidder, address(0));
        assertEq(nft.ownerOf(1), ADMIN);
    }

    function test_endBiddingRevertTwice() public {
        uint256 id = _startAuction(address(usdc));
        _settle(id);
        vm.prank(ADMIN);
        vm.expectRevert("Auction not ended");
        auction.endBidding(id);
    }

    // ==================== 手续费配置 ====================

    function test_setFeeTiers() public {
        MyNFTAuctionV2.FeeTier[] memory tiers = new MyNFTAuctionV2.FeeTier[](3);
        tiers[0] = MyNFTAuctionV2.FeeTier(100e8, 500);
        tiers[1] = MyNFTAuctionV2.FeeTier(1000e8, 300);
        tiers[2] = MyNFTAuctionV2.FeeTier(type(uint256).max, 150);

        vm.prank(ADMIN);
        auction.setFeeTiers(tiers, 200);

        (uint256 maxUsdValue, uint256 feeBps) = auction.feeTiers(0);
        assertEq(maxUsdValue, 100e8);
        assertEq(feeBps, 500);
        (maxUsdValue, feeBps) = auction.feeTiers(2);
        assertEq(maxUsdValue, type(uint256).max);
        assertEq(feeBps, 150);
        assertEq(auction.fallbackFeeBps(), 200);
    }

    function test_setFeeTiersReplacesPreviousTiers() public {
        vm.prank(ADMIN);
        auction.setFeeTiers(_oneTier(100e8, 500), 200);

        vm.prank(ADMIN);
        auction.setFeeTiers(_oneTier(1000e8, 300), 150);

        (uint256 maxUsdValue, uint256 feeBps) = auction.feeTiers(0);
        assertEq(maxUsdValue, 1000e8);
        assertEq(feeBps, 300);
        assertEq(auction.fallbackFeeBps(), 150);
    }

    function test_setFeeTiersOnlyAdmin() public {
        MyNFTAuctionV2.FeeTier[] memory tiers = new MyNFTAuctionV2.FeeTier[](0);
        vm.prank(SELLER);
        vm.expectRevert("not admin");
        auction.setFeeTiers(tiers, 200);
    }

    function test_setFeeTiersRevertTooManyTiers() public {
        MyNFTAuctionV2.FeeTier[] memory tiers = new MyNFTAuctionV2.FeeTier[](6);
        for (uint256 i = 0; i < tiers.length; i++) {
            tiers[i] = MyNFTAuctionV2.FeeTier((i + 1) * 100e8, 100);
        }
        vm.prank(ADMIN);
        vm.expectRevert("too many tiers");
        auction.setFeeTiers(tiers, 200);
    }

    function test_setFeeTiersRevertEmptyTiers() public {
        MyNFTAuctionV2.FeeTier[] memory tiers = new MyNFTAuctionV2.FeeTier[](0);
        vm.prank(ADMIN);
        vm.expectRevert("too many tiers");
        auction.setFeeTiers(tiers, 200);
    }

    function test_setFeeTiersRevertInvalidFee() public {
        MyNFTAuctionV2.FeeTier[] memory tiers = _oneTier(100e8, 1001);
        vm.prank(ADMIN);
        vm.expectRevert("fee too high");
        auction.setFeeTiers(tiers, 200);

        vm.prank(ADMIN);
        vm.expectRevert("fallback too high");
        auction.setFeeTiers(_oneTier(100e8, 100), 1001);

        vm.prank(ADMIN);
        vm.expectRevert("fallback too high");
        auction.setFeeTiers(_oneTier(100e8, 100), 0);
    }

    function test_setFeeTiersRevertNotAscending() public {
        MyNFTAuctionV2.FeeTier[] memory tiers = new MyNFTAuctionV2.FeeTier[](2);
        tiers[0] = MyNFTAuctionV2.FeeTier(1000e8, 500);
        tiers[1] = MyNFTAuctionV2.FeeTier(100e8, 300);
        vm.prank(ADMIN);
        vm.expectRevert("not strictly ascending");
        auction.setFeeTiers(tiers, 200);

        // 相等同样不满足严格递增
        tiers[1] = MyNFTAuctionV2.FeeTier(1000e8, 300);
        vm.prank(ADMIN);
        vm.expectRevert("not strictly ascending");
        auction.setFeeTiers(tiers, 200);
    }

    function test_setFeeRecipient() public {
        vm.prank(ADMIN);
        auction.setFeeRecipient(BIDDER1);
        assertEq(auction.getFeeRecipient(), BIDDER1);
    }

    function test_setFeeRecipientOnlyAdmin() public {
        vm.prank(SELLER);
        vm.expectRevert("not admin");
        auction.setFeeRecipient(SELLER);
    }

    function test_setFeeRecipientRevertZero() public {
        vm.prank(ADMIN);
        vm.expectRevert("feeRecipient is zero address");
        auction.setFeeRecipient(address(0));
    }

    // ==================== withdraw ====================

    function test_withdrawRevertBeforeEnd() public {
        uint256 id = _startAuction(address(usdc));
        vm.prank(BIDDER1);
        auction.bid{value: 1 ether}(id, 1 ether);

        vm.prank(BIDDER1);
        vm.expectRevert("Auction not ended");
        auction.withdraw(id);

        vm.warp(block.timestamp + DURATION + 1);
        vm.prank(BIDDER1);
        vm.expectRevert("auction not ended");
        auction.withdraw(id);
    }

    /// @dev V2 结算：卖家领取成交价扣除手续费后的净额，手续费进入 feeRecipient；
    ///      最高出价者仅取回此前被超越时的报价，成交价不再退还。
    function test_withdrawSellerReceivesBidMinusFee() public {
        uint256 id = _startAuction(address(usdc));
        vm.prank(BIDDER1);
        auction.bid{value: 1 ether}(id, 1 ether);
        _settle(id);

        uint256 fee = _expectedFee(1 ether, DEFAULT_FEE_BPS);
        uint256 sellerBefore = ADMIN.balance;

        vm.prank(ADMIN);
        auction.withdraw(id);

        assertEq(ADMIN.balance, sellerBefore + 1 ether - fee);
        // 手续费进入待领映射，不再直接转给接收方
        assertEq(auction.pendingEthFee(FEE_RECIPIENT), fee);
        assertEq(address(auction).balance, fee);
    }

    function test_withdrawSellerCannotSettleTwice() public {
        uint256 id = _startAuction(address(usdc));
        vm.prank(BIDDER1);
        auction.bid{value: 1 ether}(id, 1 ether);
        _settle(id);

        vm.prank(ADMIN);
        auction.withdraw(id);
        assertTrue(auction.sellerSettled(id));

        vm.prank(ADMIN);
        vm.expectRevert("seller already settled");
        auction.withdraw(id);
    }

    function test_withdrawSellerTokenCannotSettleTwice() public {
        uint256 id = _startAuction(address(usdc));
        vm.prank(BIDDER1);
        usdc.approve(address(auction), 100e6);
        vm.prank(BIDDER1);
        auction.bid(id, 100e6);
        _settle(id);

        vm.prank(ADMIN);
        auction.withdraw(id);

        vm.prank(ADMIN);
        vm.expectRevert("seller already settled");
        auction.withdraw(id);
    }

    function test_withdrawSellerRevertIfNotEndedAfterDuration() public {
        uint256 id = _startAuction(address(usdc));
        vm.prank(BIDDER1);
        auction.bid{value: 1 ether}(id, 1 ether);
        vm.warp(block.timestamp + DURATION + 1);

        vm.prank(ADMIN);
        vm.expectRevert("auction not ended");
        auction.withdraw(id);
    }

    function test_withdrawSellerTokenFee() public {
        uint256 id = _startAuction(address(usdc));
        vm.prank(BIDDER1);
        usdc.approve(address(auction), 100e6);
        vm.prank(BIDDER1);
        auction.bid(id, 100e6);
        _settle(id);

        uint256 fee = _expectedTokenFee(100e6, DEFAULT_FEE_BPS); // 5 USDC
        uint256 sellerBefore = usdc.balanceOf(ADMIN);

        vm.prank(ADMIN);
        auction.withdraw(id);

        assertEq(auction.pendingTokenFee(FEE_RECIPIENT, address(usdc)), fee);
        assertEq(usdc.balanceOf(ADMIN), sellerBefore + 100e6 - fee);
        assertEq(usdc.balanceOf(address(auction)), fee);
    }

    function test_withdrawNonHighestBidderToken() public {
        uint256 id = _startAuction(address(usdc));
        vm.prank(BIDDER1);
        usdc.approve(address(auction), 100e6);
        vm.prank(BIDDER1);
        auction.bid(id, 100e6);

        vm.prank(BIDDER2);
        usdc.approve(address(auction), 200e6);
        vm.prank(BIDDER2);
        auction.bid(id, 200e6);
        _settle(id);

        uint256 before = usdc.balanceOf(BIDDER1);
        vm.prank(BIDDER1);
        auction.withdraw(id);

        // 被超越时登记的是 BIDDER1 自己的原出价 100 USDC
        assertEq(usdc.balanceOf(BIDDER1), before + 100e6);
        assertEq(auction.tokenBids(id, BIDDER1), 0);
    }

    function test_withdrawHighestBidderGetsOnlyOutbidRefund() public {
        uint256 id = _startAuction(address(usdc));
        vm.prank(BIDDER1);
        auction.bid{value: 2 ether}(id, 2 ether);
        vm.prank(BIDDER2);
        auction.bid{value: 3 ether}(id, 3 ether);
        vm.prank(BIDDER1);
        auction.bid{value: 4 ether}(id, 4 ether);
        _settle(id);

        // BIDDER1 最终以 4 ETH 成交，此前被 BIDDER2 超越时登记的是其原出价 2 ETH
        uint256 refund = auction.ethBids(id, BIDDER1);
        assertEq(refund, 2 ether);
        uint256 bidderBefore = BIDDER1.balance;
        uint256 sellerBefore = ADMIN.balance;
        uint256 recipientBefore = FEE_RECIPIENT.balance;

        vm.prank(BIDDER1);
        auction.withdraw(id);

        assertEq(BIDDER1.balance, bidderBefore + refund);
        assertEq(auction.ethBids(id, BIDDER1), 0);
        // 最高出价者提现不影响卖家与手续费接收方
        assertEq(ADMIN.balance, sellerBefore);
        assertEq(FEE_RECIPIENT.balance, recipientBefore);
    }

    /// @dev 最高出价者若没有被超越的报价记录，V2 会拒绝其提现
    function test_withdrawHighestBidderWithoutPriorBidReverts() public {
        uint256 id = _startAuction(address(usdc));
        vm.prank(BIDDER1);
        auction.bid{value: 1 ether}(id, 1 ether);
        _settle(id);

        vm.prank(BIDDER1);
        vm.expectRevert("bidAmount is zero");
        auction.withdraw(id);
    }

    function test_withdrawNonHighestBidder() public {
        uint256 id = _startAuction(address(usdc));
        vm.prank(BIDDER1);
        auction.bid{value: 2 ether}(id, 2 ether);
        vm.prank(BIDDER2);
        auction.bid{value: 3 ether}(id, 3 ether);
        _settle(id);

        uint256 bidderBefore = BIDDER1.balance;
        vm.expectEmit();
        emit MyNFTAuction.Withdraw(BIDDER1, 2 ether);
        vm.prank(BIDDER1);
        auction.withdraw(id);

        assertEq(BIDDER1.balance, bidderBefore + 2 ether);
        assertEq(auction.ethBids(id, BIDDER1), 0);
    }

    function test_withdrawUsesFallbackFeeWhenAboveTiers() public {
        MyNFTAuctionV2.FeeTier[] memory tiers = new MyNFTAuctionV2.FeeTier[](2);
        tiers[0] = MyNFTAuctionV2.FeeTier(100e8, 500);
        tiers[1] = MyNFTAuctionV2.FeeTier(1000e8, 300);
        vm.prank(ADMIN);
        auction.setFeeTiers(tiers, 150);

        uint256 id = _startAuction(address(usdc));
        // 1 ETH = 2000e8 USD，超出所有档位，使用兜底费率 150 bps
        vm.prank(BIDDER1);
        auction.bid{value: 1 ether}(id, 1 ether);
        _settle(id);

        uint256 fee = _expectedFee(1 ether, 150);
        uint256 sellerBefore = ADMIN.balance;

        vm.prank(ADMIN);
        auction.withdraw(id);

        assertEq(auction.pendingEthFee(FEE_RECIPIENT), fee);
        assertEq(ADMIN.balance, sellerBefore + 1 ether - fee);
    }

    function test_withdrawUsesTierFee() public {
        MyNFTAuctionV2.FeeTier[] memory tiers = new MyNFTAuctionV2.FeeTier[](2);
        tiers[0] = MyNFTAuctionV2.FeeTier(100e8, 500);
        tiers[1] = MyNFTAuctionV2.FeeTier(1000e8, 300);
        vm.prank(ADMIN);
        auction.setFeeTiers(tiers, 150);

        uint256 id = _startAuction(address(usdc));
        // 0.1 ETH = 200e8 USD，命中第二档 300 bps
        vm.prank(BIDDER1);
        auction.bid{value: 0.1 ether}(id, 0.1 ether);
        _settle(id);

        uint256 fee = _expectedFee(0.1 ether, 300);
        uint256 sellerBefore = ADMIN.balance;

        vm.prank(ADMIN);
        auction.withdraw(id);

        assertEq(auction.pendingEthFee(FEE_RECIPIENT), fee);
        assertEq(ADMIN.balance, sellerBefore + 0.1 ether - fee);
    }

    function test_withdrawUsesFirstTierFee() public {
        vm.prank(ADMIN);
        auction.setFeeTiers(_oneTier(1000e8, 500), 100);

        uint256 id = _startAuction(address(usdc));
        // 0.01 ETH = 20e8 USD < 1000e8，命中首档 500 bps
        vm.prank(BIDDER1);
        auction.bid{value: 0.01 ether}(id, 0.01 ether);
        _settle(id);

        uint256 fee = _expectedFee(0.01 ether, 500);

        vm.prank(ADMIN);
        auction.withdraw(id);

        assertEq(auction.pendingEthFee(FEE_RECIPIENT), fee);
    }

    function test_withdrawFeeGoesToUpdatedRecipient() public {
        vm.prank(ADMIN);
        auction.setFeeRecipient(BIDDER2);

        uint256 id = _startAuction(address(usdc));
        vm.prank(BIDDER1);
        auction.bid{value: 1 ether}(id, 1 ether);
        _settle(id);

        uint256 fee = _expectedFee(1 ether, DEFAULT_FEE_BPS);

        vm.prank(ADMIN);
        auction.withdraw(id);

        assertEq(auction.pendingEthFee(BIDDER2), fee);
        assertEq(auction.pendingEthFee(FEE_RECIPIENT), 0);
    }

    /// @dev 流拍无成交价，卖家提现被 highestBid is 0 拦截
    function test_withdrawNoBidReverts() public {
        uint256 id = _startAuction(address(usdc));
        _settle(id);

        vm.prank(ADMIN);
        vm.expectRevert("highestBid is 0");
        auction.withdraw(id);
        assertEq(FEE_RECIPIENT.balance, 0);
    }

    // ==================== 手续费领取（pull 模式） ====================

    function test_withdrawFeeEth() public {
        uint256 id = _startAuction(address(usdc));
        vm.prank(BIDDER1);
        auction.bid{value: 1 ether}(id, 1 ether);
        _settle(id);

        uint256 fee = _expectedFee(1 ether, DEFAULT_FEE_BPS);
        vm.prank(ADMIN);
        auction.withdraw(id);
        assertEq(auction.pendingEthFee(FEE_RECIPIENT), fee);

        uint256 recipientBefore = FEE_RECIPIENT.balance;
        vm.expectEmit();
        emit MyNFTAuctionV2.FeeWithdrawn(FEE_RECIPIENT, address(0), fee);
        vm.prank(FEE_RECIPIENT);
        auction.withdrawFee(address(0));

        assertEq(FEE_RECIPIENT.balance, recipientBefore + fee);
        assertEq(auction.pendingEthFee(FEE_RECIPIENT), 0);
        assertEq(address(auction).balance, 0);
    }

    function test_withdrawFeeToken() public {
        uint256 id = _startAuction(address(usdc));
        vm.prank(BIDDER1);
        usdc.approve(address(auction), 100e6);
        vm.prank(BIDDER1);
        auction.bid(id, 100e6);
        _settle(id);

        uint256 fee = _expectedTokenFee(100e6, DEFAULT_FEE_BPS);
        vm.prank(ADMIN);
        auction.withdraw(id);

        uint256 recipientBefore = usdc.balanceOf(FEE_RECIPIENT);
        vm.expectEmit();
        emit MyNFTAuctionV2.FeeWithdrawn(FEE_RECIPIENT, address(usdc), fee);
        vm.prank(FEE_RECIPIENT);
        auction.withdrawFee(address(usdc));

        assertEq(usdc.balanceOf(FEE_RECIPIENT), recipientBefore + fee);
        assertEq(auction.pendingTokenFee(FEE_RECIPIENT, address(usdc)), 0);
        assertEq(usdc.balanceOf(address(auction)), 0);
    }

    function test_withdrawFeeRevertNoPending() public {
        vm.prank(FEE_RECIPIENT);
        vm.expectRevert("no pending fee");
        auction.withdrawFee(address(0));

        vm.prank(FEE_RECIPIENT);
        vm.expectRevert("no pending fee");
        auction.withdrawFee(address(usdc));
    }

    /// @dev 接收方是无法接收 ETH 的合约时，卖家结算不受影响（pull 模式核心目的）
    function test_sellerSettleNotBlockedByBadFeeRecipient() public {
        address badRecipient = address(new NonReceiver());
        vm.prank(ADMIN);
        auction.setFeeRecipient(badRecipient);

        uint256 id = _startAuction(address(usdc));
        vm.prank(BIDDER1);
        auction.bid{value: 1 ether}(id, 1 ether);
        _settle(id);

        uint256 fee = _expectedFee(1 ether, DEFAULT_FEE_BPS);
        uint256 sellerBefore = ADMIN.balance;

        // 卖家仍能正常结算，手续费滞留为待领
        vm.prank(ADMIN);
        auction.withdraw(id);
        assertEq(ADMIN.balance, sellerBefore + 1 ether - fee);
        assertEq(auction.pendingEthFee(badRecipient), fee);
    }

    // ==================== 配置变更事件 ====================

    function test_setFeeTiersEmitsEvents() public {
        MyNFTAuctionV2.FeeTier[] memory tiers = _oneTier(1000e8, 300);
        vm.prank(ADMIN);
        vm.expectEmit();
        emit MyNFTAuctionV2.FallbackFeeBpsUpdated(DEFAULT_FEE_BPS, 150);
        auction.setFeeTiers(tiers, 150);

        // 再单独校验 FeeTiersUpdated
        vm.expectEmit();
        emit MyNFTAuctionV2.FeeTiersUpdated(1, 150);
        vm.prank(ADMIN);
        auction.setFeeTiers(tiers, 150);
    }

    function test_setFeeRecipientEmitsEvent() public {
        vm.expectEmit();
        emit MyNFTAuctionV2.FeeRecipientUpdated(FEE_RECIPIENT, BIDDER1);
        vm.prank(ADMIN);
        auction.setFeeRecipient(BIDDER1);
    }

    // ==================== 5 条边界用例 ====================

    /// @dev 起拍价相等：bidPrice == startingPriceInDollar 时严格大于校验应拒绝，最小增量即可通过
    function test_bidRevertStartingPriceEqual() public {
        uint256 id = _startAuction(address(usdc));

        // 0.005 ETH * 2000 USD/ETH = 10e8 USD，与起拍价 10e8 完全相等
        vm.prank(BIDDER1);
        vm.expectRevert("below starting price");
        auction.bid{value: 0.005 ether}(id, 0.005 ether);

        // 10 USDC 折合 10e8 USD，同样与起拍价相等
        vm.prank(BIDDER1);
        usdc.approve(address(auction), 10e6 + 1);
        vm.prank(BIDDER1);
        vm.expectRevert("below starting price");
        auction.bid(id, 10e6);

        // 多 1 个最小 token 单位（0.000001 USD）即可超过起拍价
        vm.prank(BIDDER1);
        auction.bid(id, 10e6 + 1);
        assertEq(_getAuction(id).highestBidInDollar, 10e8 + 100);
    }

    /// @dev 最高价相等：bidPrice == highestBidInDollar 时严格大于校验应拒绝
    function test_bidRevertHighestBidEqual() public {
        uint256 id = _startAuction(address(usdc));
        vm.prank(BIDDER1);
        auction.bid{value: 0.01 ether}(id, 0.01 ether); // 20e8 USD
        assertEq(_getAuction(id).highestBidInDollar, 20e8);

        // 相同 ETH 金额折合 20e8 USD，与最高价相等
        vm.prank(BIDDER2);
        vm.expectRevert("below highest bid");
        auction.bid{value: 0.01 ether}(id, 0.01 ether);

        // 20 USDC 折合 20e8 USD，同样与最高价相等
        vm.prank(BIDDER2);
        usdc.approve(address(auction), 20e6 + 1);
        vm.prank(BIDDER2);
        vm.expectRevert("below highest bid");
        auction.bid(id, 20e6);

        vm.prank(BIDDER2);
        auction.bid(id, 20e6 + 1); // 20e8 + 100 USD
        assertEq(_getAuction(id).highestBidder, BIDDER2);
        assertEq(_getAuction(id).highestBidInDollar, 20e8 + 100);
        assertEq(auction.ethBids(id, BIDDER1), 0.01 ether);
    }

    /// @dev 档位边界：命中条件是 "< maxUsdValue"，恰好等于档位上限时落入下一档/兜底费率
    function test_feeTierBoundaryAtExactMaxUsdValue() public {
        MyNFTAuctionV2.FeeTier[] memory tiers = new MyNFTAuctionV2.FeeTier[](2);
        tiers[0] = MyNFTAuctionV2.FeeTier(100e8, 500);
        tiers[1] = MyNFTAuctionV2.FeeTier(1000e8, 300);
        vm.prank(ADMIN);
        auction.setFeeTiers(tiers, 150);

        // 刚好低于首档上限 100e8：命中首档 500 bps
        uint256 id1 = _startNewNftAuction(2);
        uint256 bidBelow = 0.05 ether - 5e9; // 100e8 - 1000 USD
        vm.prank(BIDDER1);
        auction.bid{value: bidBelow}(id1, bidBelow);
        _settleAndSettleSeller(id1);
        uint256 fee1 = _expectedFee(bidBelow, 500);
        assertEq(auction.pendingEthFee(FEE_RECIPIENT), fee1);

        // 恰好等于首档上限 100e8：不命中首档，落入第二档 300 bps
        uint256 id2 = _startNewNftAuction(3);
        vm.prank(BIDDER2);
        auction.bid{value: 0.05 ether}(id2, 0.05 ether); // 100e8 USD
        _settleAndSettleSeller(id2);
        uint256 fee2 = _expectedFee(0.05 ether, 300);
        assertEq(auction.pendingEthFee(FEE_RECIPIENT), fee1 + fee2);

        // 恰好等于第二档上限 1000e8：不命中任何档位，落入兜底 150 bps
        uint256 id3 = _startNewNftAuction(4);
        vm.prank(BIDDER1);
        auction.bid{value: 0.5 ether}(id3, 0.5 ether); // 1000e8 USD
        _settleAndSettleSeller(id3);
        uint256 fee3 = _expectedFee(0.5 ether, 150);
        assertEq(auction.pendingEthFee(FEE_RECIPIENT), fee1 + fee2 + fee3);
    }

    /// @dev feeBps == MAX_FEE_BPS(1000)：10% 硬顶允许，1001 拒绝
    function test_feeBpsAtMax1000() public {
        MyNFTAuctionV2 fresh = _deployProxyV2();
        vm.prank(ADMIN);
        fresh.initializeV2(1000);
        assertEq(fresh.fallbackFeeBps(), 1000);

        vm.prank(ADMIN);
        auction.setFeeTiers(_oneTier(type(uint256).max, 1000), 1000);

        uint256 id = _startAuction(address(usdc));
        vm.prank(BIDDER1);
        auction.bid{value: 1 ether}(id, 1 ether);
        _settle(id);

        uint256 fee = _expectedFee(1 ether, 1000); // 0.1 ether
        assertEq(fee, 0.1 ether);
        uint256 sellerBefore = ADMIN.balance;
        vm.prank(ADMIN);
        auction.withdraw(id);

        assertEq(auction.pendingEthFee(FEE_RECIPIENT), fee);
        assertEq(ADMIN.balance, sellerBefore + 1 ether - fee);
    }

    /// @dev 两场拍卖手续费累加到同一接收方的待领余额，并可一次性领取
    function test_feeAccumulatesAcrossTwoAuctions() public {
        uint256 id1 = _startAuction(address(usdc));
        vm.prank(BIDDER1);
        auction.bid{value: 0.1 ether}(id1, 0.1 ether);
        _settleAndSettleSeller(id1);
        uint256 fee1 = _expectedFee(0.1 ether, DEFAULT_FEE_BPS);

        uint256 id2 = _startNewNftAuction(2);
        vm.prank(BIDDER2);
        auction.bid{value: 1 ether}(id2, 1 ether);
        _settleAndSettleSeller(id2);
        uint256 fee2 = _expectedFee(1 ether, DEFAULT_FEE_BPS);

        assertEq(auction.pendingEthFee(FEE_RECIPIENT), fee1 + fee2);
        assertEq(address(auction).balance, fee1 + fee2);

        uint256 recipientBefore = FEE_RECIPIENT.balance;
        vm.prank(FEE_RECIPIENT);
        auction.withdrawFee(address(0));
        assertEq(FEE_RECIPIENT.balance, recipientBefore + fee1 + fee2);
        assertEq(auction.pendingEthFee(FEE_RECIPIENT), 0);
        assertEq(address(auction).balance, 0);
    }
}

/// @dev 无 receive/fallback，无法接收 ETH 的合约
contract NonReceiver {
    receive() external payable {
        revert("cannot receive");
    }
}

// ==================== MyNFT 覆盖率补充 ====================
contract MyNFTTest is Test {
    MyNFT private nft;
    address private constant OWNER = address(0xA11CE);
    address private constant OTHER = address(0xB0B);

    function setUp() public {
        vm.prank(OWNER);
        nft = new MyNFT();
    }

    function test_constructorMintsToken1ToOwner() public view {
        assertEq(nft.ownerOf(1), OWNER);
    }

    function test_mintByOwner() public {
        vm.prank(OWNER);
        nft.mint(OTHER, 2);
        assertEq(nft.ownerOf(2), OTHER);
    }

    function test_mintRevertNotOwner() public {
        vm.prank(OTHER);
        vm.expectRevert("not owner");
        nft.mint(OTHER, 2);
    }

    function test_burnByOwner() public {
        vm.prank(OWNER);
        nft.burn(1);
        assertEq(nft.balanceOf(OWNER), 0);
    }

    function test_burnRevertNotOwner() public {
        vm.prank(OTHER);
        vm.expectRevert("not owner");
        nft.burn(1);
    }

    function test_burnRevertNotTokenOwner() public {
        vm.prank(OWNER);
        nft.transferFrom(OWNER, OTHER, 1);
        vm.prank(OWNER);
        vm.expectRevert("not owner");
        nft.burn(1);
    }
}

// ==================== V1 覆盖率补充：部署 V1 代理，覆盖 V1 独有的 withdraw/getVersion/_toUsd 分支 ====================
contract MyNFTAuctionV1Test is Test {
    MyNFTAuction private auction;
    MyNFT private nft;
    MockERC20 private usdc;

    address private constant PROXY_ADMIN = address(0x11);
    address private constant ADMIN = address(0xf39Fd6e51aad88F6F4ce6aB8827279cffFb92266);
    address private constant SELLER = address(0x70997970C51812dc3A010C7d01b50e0d17dc79C8);
    address private constant BIDDER1 = address(0x23618e81E3f5cdF7f54C3d65f7FBc0aBf5B21E8f);
    address private constant BIDDER2 = address(0x90F79bf6EB2c4f870365E785982E1f101E93b906);

    address private constant ETH_USD_FEED = 0x694AA1769357215DE4FAC081bf1f309aDC325306;
    address private constant USDC_USD_FEED = 0xA2F78ab2355fe2f984D808B5CeE7FD0A93D5270E;
    address private constant USDC = 0x1c7D4B196Cb0C7B01d743Fbc6116a902379C7238;
    int256 private constant ETH_PRICE = 2000e8;
    int256 private constant USDC_PRICE = 1e8;
    uint256 private constant START_PRICE = 10e8;
    uint256 private constant DURATION = 3600;

    function setUp() public {
        _mockFeed(ETH_USD_FEED, ETH_PRICE, 8);
        _mockFeed(USDC_USD_FEED, USDC_PRICE, 8);
        // 为适配 start() 现有的 paymentToken == 0x1c7D4B196Cb0C7B01d743Fbc6116a902379C7238 白名单，
        // 用 vm.etch(USDC, type(MockERC20).runtimeCode) 在该固定地址部署测试 ERC20 运行时代码，使代币出价/结算可本地执行
        vm.etch(USDC, type(MockERC20).runtimeCode);
        usdc = MockERC20(USDC);

        MyNFTAuction impl = new MyNFTAuction();
        bytes memory initData = abi.encodeCall(MyNFTAuction.initialize, (ADMIN));
        TransparentUpgradeableProxy proxy = new TransparentUpgradeableProxy(address(impl), PROXY_ADMIN, initData);
        auction = MyNFTAuction(address(proxy));

        // 真实代理 delegatecall 到实现的 onERC721Received，无需 mock 回调即可 start()

        vm.prank(ADMIN);
        nft = new MyNFT();
        vm.deal(ADMIN, 100 ether);
        vm.deal(BIDDER1, 100 ether);
        vm.deal(BIDDER2, 100 ether);
        usdc.mint(BIDDER1, 1_000_000e6);
        usdc.mint(BIDDER2, 1_000_000e6);
    }

    function _mockFeed(address feed, int256 answer, uint8 decimals) private {
        vm.mockCall(
            feed,
            abi.encodeWithSelector(AggregatorV3Interface.latestRoundData.selector),
            abi.encode(uint80(1), answer, uint256(block.timestamp), uint256(block.timestamp), uint80(1))
        );
        vm.mockCall(feed, abi.encodeWithSelector(AggregatorV3Interface.decimals.selector), abi.encode(decimals));
    }

    function _startAuction(address paymentToken) private returns (uint256 id) {
        vm.prank(ADMIN);
        nft.approve(address(auction), 1);
        vm.prank(ADMIN);
        auction.start(ADMIN, 1, address(nft), START_PRICE, DURATION, paymentToken);
        id = auction.auctionId();
    }

    function _settle(uint256 id) private {
        vm.warp(block.timestamp + DURATION + 1);
        vm.prank(ADMIN);
        auction.endBidding(id);
    }

    function test_v1_getVersion() public view {
        assertEq(auction.getVersion(), "MyNFTAuctionV1");
    }

    function test_v1_initializeRejectsZeroAdmin() public {
        MyNFTAuction impl = new MyNFTAuction();
        // 用 getVersion 作为 initData，使代理构造成功但不执行 initialize
        bytes memory initData = abi.encodeCall(MyNFTAuction.getVersion, ());
        TransparentUpgradeableProxy proxy = new TransparentUpgradeableProxy(address(impl), PROXY_ADMIN, initData);
        vm.expectRevert("invalid admin");
        MyNFTAuction(address(proxy)).initialize(address(0));
    }

    function test_v1_initializeOnlyOnce() public {
        vm.prank(ADMIN);
        vm.expectRevert(Initializable.InvalidInitialization.selector);
        auction.initialize(ADMIN);
    }

    function test_v1_sellerWithdrawEth() public {
        uint256 id = _startAuction(address(usdc));
        vm.prank(BIDDER1);
        auction.bid{value: 1 ether}(id, 1 ether);
        // V1 withdraw 为拉取模式：到期后直接由 withdraw 标记结束并结算
        vm.warp(block.timestamp + DURATION + 1);

        uint256 sellerBefore = ADMIN.balance;
        vm.prank(ADMIN);
        auction.withdraw(id);

        assertEq(ADMIN.balance, sellerBefore + 1 ether);
        assertEq(address(auction).balance, 0);
        assertTrue(auction.sellerSettled(id));
    }

    function test_v1_sellerWithdrawToken() public {
        uint256 id = _startAuction(address(usdc));
        vm.prank(BIDDER1);
        usdc.approve(address(auction), 100e6);
        vm.prank(BIDDER1);
        auction.bid(id, 100e6);
        vm.warp(block.timestamp + DURATION + 1);

        uint256 sellerBefore = usdc.balanceOf(ADMIN);
        vm.prank(ADMIN);
        auction.withdraw(id);

        assertEq(usdc.balanceOf(ADMIN), sellerBefore + 100e6);
        assertEq(usdc.balanceOf(address(auction)), 0);
    }

    function test_v1_sellerCannotWithdrawTwice() public {
        uint256 id = _startAuction(address(usdc));
        vm.prank(BIDDER1);
        auction.bid{value: 1 ether}(id, 1 ether);
        vm.warp(block.timestamp + DURATION + 1);

        vm.prank(ADMIN);
        auction.withdraw(id);
        // 首次 withdraw 已将 auction.end 置为 true，二次调用被前置校验拦截
        vm.prank(ADMIN);
        vm.expectRevert("Auction not ended");
        auction.withdraw(id);
    }

    function test_v1_sellerWithdrawNoBidReverts() public {
        uint256 id = _startAuction(address(usdc));
        vm.warp(block.timestamp + DURATION + 1);

        vm.prank(ADMIN);
        vm.expectRevert("bidAmount is zero");
        auction.withdraw(id);
    }

    function test_v1_withdrawBeforeEndReverts() public {
        uint256 id = _startAuction(address(usdc));
        vm.prank(BIDDER1);
        auction.bid{value: 1 ether}(id, 1 ether);

        vm.prank(BIDDER1);
        vm.expectRevert("Auction not ended");
        auction.withdraw(id);
    }

    function test_v1_bidderRefundEth() public {
        uint256 id = _startAuction(address(usdc));
        vm.prank(BIDDER1);
        auction.bid{value: 2 ether}(id, 2 ether);
        vm.prank(BIDDER2);
        auction.bid{value: 3 ether}(id, 3 ether);
        vm.warp(block.timestamp + DURATION + 1);

        uint256 before = BIDDER1.balance;
        vm.prank(BIDDER1);
        auction.withdraw(id);
        assertEq(BIDDER1.balance, before + 2 ether);
        assertEq(auction.ethBids(id, BIDDER1), 0);
    }

    function test_v1_bidderRefundToken() public {
        uint256 id = _startAuction(address(usdc));
        vm.prank(BIDDER1);
        usdc.approve(address(auction), 100e6);
        vm.prank(BIDDER1);
        auction.bid(id, 100e6);
        vm.prank(BIDDER2);
        usdc.approve(address(auction), 200e6);
        vm.prank(BIDDER2);
        auction.bid(id, 200e6);
        vm.warp(block.timestamp + DURATION + 1);

        uint256 before = usdc.balanceOf(BIDDER1);
        vm.prank(BIDDER1);
        auction.withdraw(id);
        assertEq(usdc.balanceOf(BIDDER1), before + 100e6);
        assertEq(auction.tokenBids(id, BIDDER1), 0);
    }

    function test_v1_bidderNoRefundReverts() public {
        uint256 id = _startAuction(address(usdc));
        vm.prank(BIDDER1);
        auction.bid{value: 1 ether}(id, 1 ether);
        vm.warp(block.timestamp + DURATION + 1);

        vm.prank(BIDDER1);
        vm.expectRevert("bidAmount is zero");
        auction.withdraw(id);
    }

    /// @dev 覆盖 _toUsd 中 priceDecimals < USD_DECIMALS 的分支
    function test_v1_toUsdLowPriceDecimals() public {
        _mockFeed(ETH_USD_FEED, 2000e6, 6);
        uint256 id = _startAuction(address(usdc));
        vm.prank(BIDDER1);
        auction.bid{value: 1 ether}(id, 1 ether);
        // 1 ETH * 2000 USD(6位) -> 2000e8
        assertEq(_getHighestBidInDollar(id), 2000e8);
    }

    /// @dev 覆盖 _toUsd 中 priceDecimals > USD_DECIMALS 的分支
    function test_v1_toUsdHighPriceDecimals() public {
        _mockFeed(ETH_USD_FEED, 2000e10, 10);
        uint256 id = _startAuction(address(usdc));
        vm.prank(BIDDER1);
        auction.bid{value: 1 ether}(id, 1 ether);
        assertEq(_getHighestBidInDollar(id), 2000e8);
    }

    function _getHighestBidInDollar(uint256 id) private view returns (uint256) {
        bytes memory data = auction.getAuctionBytes(id);
        return abi.decode(data, (AuctionView)).highestBidInDollar;
    }

    // ---- V1 start / cancel / bid 失败分支 ----
    function test_v1_startOnlyAdmin() public {
        vm.prank(SELLER);
        vm.expectRevert("not admin");
        auction.start(ADMIN, 1, address(nft), START_PRICE, DURATION, address(usdc));
    }

    function test_v1_startRevertSellerZero() public {
        vm.prank(ADMIN);
        vm.expectRevert("invalid seller");
        auction.start(address(0), 1, address(nft), START_PRICE, DURATION, address(usdc));
    }

    function test_v1_startRevertNftZero() public {
        vm.prank(ADMIN);
        vm.expectRevert("Invalid NFT contract");
        auction.start(ADMIN, 1, address(0), START_PRICE, DURATION, address(usdc));
    }

    function test_v1_startRevertDuration() public {
        vm.prank(ADMIN);
        vm.expectRevert("duration not lt 1 min");
        auction.start(ADMIN, 1, address(nft), START_PRICE, 59, address(usdc));
    }

    function test_v1_startRevertPaymentTokenZero() public {
        vm.prank(ADMIN);
        vm.expectRevert("invalid payment token");
        auction.start(ADMIN, 1, address(nft), START_PRICE, DURATION, address(0));
    }

    function test_v1_startRevertNotOwner() public {
        vm.prank(ADMIN);
        nft.transferFrom(ADMIN, SELLER, 1);
        vm.prank(ADMIN);
        vm.expectRevert("Not the owner");
        auction.start(ADMIN, 1, address(nft), START_PRICE, DURATION, address(usdc));
    }

    function test_v1_startRevertNotApproved() public {
        vm.prank(ADMIN);
        vm.expectRevert("Marketplace not approved");
        auction.start(ADMIN, 1, address(nft), START_PRICE, DURATION, address(usdc));
    }

    function test_v1_cancelOnlyAdmin() public {
        uint256 id = _startAuction(address(usdc));
        vm.prank(SELLER);
        vm.expectRevert("not admin");
        auction.cancel(id);
    }

    function test_v1_cancelNotStarted() public {
        vm.prank(ADMIN);
        vm.expectRevert("auction not started");
        auction.cancel(999);
    }

    function test_v1_cancelWithBids() public {
        uint256 id = _startAuction(address(usdc));
        vm.prank(BIDDER1);
        auction.bid{value: 1 ether}(id, 1 ether);
        vm.prank(ADMIN);
        vm.expectRevert("auction has bids");
        auction.cancel(id);
    }

    function test_v1_cancelNoBidsReturnsNft() public {
        uint256 id = _startAuction(address(usdc));
        vm.prank(ADMIN);
        auction.cancel(id);
        assertEq(nft.ownerOf(1), ADMIN);
    }

    function test_v1_bidSellerCannotBid() public {
        uint256 id = _startAuction(address(usdc));
        vm.prank(ADMIN);
        vm.expectRevert("seller cannot bid");
        auction.bid{value: 1 ether}(id, 1 ether);
    }

    function test_v1_bidAlreadyHighest() public {
        uint256 id = _startAuction(address(usdc));
        vm.prank(BIDDER1);
        auction.bid{value: 1 ether}(id, 1 ether);
        vm.prank(BIDDER1);
        vm.expectRevert("already highest bidder");
        auction.bid{value: 2 ether}(id, 2 ether);
    }

    function test_v1_bidNotStarted() public {
        vm.prank(BIDDER1);
        vm.expectRevert("auction not started");
        auction.bid{value: 1 ether}(0, 1 ether);
    }

    function test_v1_bidAfterDuration() public {
        uint256 id = _startAuction(address(usdc));
        vm.warp(block.timestamp + DURATION + 1);
        vm.prank(BIDDER1);
        vm.expectRevert("auction ended");
        auction.bid{value: 1 ether}(id, 1 ether);
    }

    function test_v1_bidAfterCancel() public {
        uint256 id = _startAuction(address(usdc));
        vm.prank(ADMIN);
        auction.cancel(id);
        vm.prank(BIDDER1);
        vm.expectRevert("auction ended");
        auction.bid{value: 1 ether}(id, 1 ether);
    }

    function test_v1_bidAmountMismatch() public {
        uint256 id = _startAuction(address(usdc));
        vm.prank(BIDDER1);
        vm.expectRevert("amount mismatch eth");
        auction.bid{value: 1 ether}(id, 2 ether);
    }

    function test_v1_bidTokenNoAllowance() public {
        uint256 id = _startAuction(address(usdc));
        vm.prank(BIDDER1);
        vm.expectRevert("bid amount too low");
        auction.bid(id, 100e6);
    }

    function test_v1_bidBelowStartingPrice() public {
        uint256 id = _startAuction(address(usdc));
        vm.prank(BIDDER1);
        vm.expectRevert("below starting price");
        auction.bid{value: 1}(id, 1);
    }

    function test_v1_bidBelowHighest() public {
        uint256 id = _startAuction(address(usdc));
        vm.prank(BIDDER1);
        auction.bid{value: 2 ether}(id, 2 ether);
        vm.prank(BIDDER2);
        vm.expectRevert("below highest bid");
        auction.bid{value: 1 ether}(id, 1 ether);
    }

    function test_v1_endBiddingBeforeDuration() public {
        uint256 id = _startAuction(address(usdc));
        vm.prank(ADMIN);
        vm.expectRevert("Auction not ended");
        auction.endBidding(id);
    }

    function test_v1_endBiddingNotAdmin() public {
        uint256 id = _startAuction(address(usdc));
        vm.warp(block.timestamp + DURATION + 1);
        vm.prank(SELLER);
        vm.expectRevert("not admin");
        auction.endBidding(id);
    }

    function test_v1_getPriceIncompleteRound() public {
        vm.mockCall(
            ETH_USD_FEED,
            abi.encodeWithSelector(AggregatorV3Interface.latestRoundData.selector),
            abi.encode(uint80(1), ETH_PRICE, uint256(block.timestamp), uint256(block.timestamp), uint80(0))
        );
        vm.expectRevert("incomplete round");
        auction.getPriceInDollarAndDecimals(1);
    }

    function test_v1_getPriceFutureUpdatedAt() public {
        vm.warp(10_000);
        vm.mockCall(
            ETH_USD_FEED,
            abi.encodeWithSelector(AggregatorV3Interface.latestRoundData.selector),
            abi.encode(uint80(1), ETH_PRICE, uint256(block.timestamp), uint256(block.timestamp + 1), uint80(1))
        );
        vm.expectRevert("invalid updatedAt");
        auction.getPriceInDollarAndDecimals(1);
    }
}

// ==================== 独立轻量合约，复刻换算逻辑以覆盖极端精度 else 分支 ====================
// 不继承 MyNFTAuctionV2，避免把庞大合约的 ABI 编码带入本合约导致栈溢出
