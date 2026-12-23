// SPDX-License-Identifier: MIT
pragma solidity 0.8.34;

import "@openzeppelin/contracts/token/ERC721/ERC721.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";
import "@openzeppelin/contracts/utils/ReentrancyGuardTransient.sol";
import {AggregatorV3Interface} from "@chainlink/contracts/src/v0.8/shared/interfaces/AggregatorV3Interface.sol";

import {IERC721Receiver} from "@openzeppelin/contracts/token/ERC721/IERC721Receiver.sol";

// 拍卖合约
contract MyNFTAuction is Initializable, ReentrancyGuardTransient {
    uint8 private constant USD_DECIMALS = 8;
    // ETH兑换USD价格feed
    address private constant ETH_USD_FEED = 0x694AA1769357215DE4FAC081bf1f309aDC325306;
    // USDC兑换USD价格feed
    address private constant USDC_USD_FEED = 0xA2F78ab2355fe2f984D808B5CeE7FD0A93D5270E;

    // 管理员地址
    address public admin;

    // 拍卖信息
    struct Auction {
        // NFT 相关信息
        bool end; // 是否结束
        IERC721 nft; // nft合约
        uint256 nftId;
        // 拍卖信息
        address payable seller; // 卖家地址
        uint256 startingTime; // 开始时间
        address highestBidder; // 最高出价者
        uint256 startingPriceInDollar; // 起拍价
        uint256 duration; // 持续时间
        // Sepolia 测试网的 USDC 地址 0x1c7D4B196Cb0C7B01d743Fbc6116a902379C7238
        address paymentToken; // 代币合约地址
        // uint8 usdDecimals; // usd价格精度
        uint256 highestBid; // 最高出价(eth or token)
        uint256 highestBidMethod; //最高出价方式(1eth 2token)
        uint256 highestBidInDollar; // 最高出价usd
        uint256 ethOrTokenUsdPrice; // 预言机ethOrToken兑Usd价格
        uint8 ethOrTokenUsdPriceDecimals; //预言机eth或token价格精度
    }

    // 拍卖id => 买家地址 => 待退ETH金额（被超越时记录该买家自己的原出价）
    mapping(uint256 => mapping(address => uint256)) public ethBids;
    // 拍卖id => 买家地址 => 待退token金额（被超越时记录该买家自己的原出价）
    mapping(uint256 => mapping(address => uint256)) public tokenBids;
    // 拍卖id
    uint256 public auctionId;
    // 拍卖id => 拍卖信息
    // 改为 internal：public 自动 getter 需返回 15 字段结构体，会导致 ABI 编码栈溢出
    // 外部查询改用 getAuctionBytes(uint256)
    mapping(uint256 => Auction) internal auctions;
    // 拍卖id => 卖家是否已结算（防止重复提现）
    mapping(uint256 => bool) public sellerSettled;

    // 拍卖开始事件(拍卖id)
    event StartBid(uint256 startingBid);
    // 出价事件(出价者 出价金额 报价方式)
    event Bid(address indexed sender, uint256 amount, uint256 bidMethod);
    // 转账事件
    event Transfer(address indexed from, address indexed to, uint256 value);
    // 提款事件(提款者 提款金额)
    event Withdraw(address indexed bidder, uint256 amount);
    // 结束拍卖事件(拍卖id)
    event EndBid(uint256 indexed auctionId, address indexed highestBidder, uint256 highestBid);

    modifier onlyAdmin() {
        require(msg.sender == admin, "not admin");
        _;
    }

    // OZ `ERC721._safeTransfer` 在转给合约地址时会回调 `onERC721Received`
    // 没有此方法拍卖发起时的转账到合约出卡死，to 参数是一个智能合约地址（而非普通的外部账户 EOA），该合约必须满足以下条件：
    // 必须实现 IERC721Receiver 接口：接收方合约必须包含 onERC721Received 函数。
    // 必须返回正确的“魔法值”：在 onERC721Received 被调用后，必须返回特定的 4 字节选择器 0x150b7a02（即 bytes4(keccak256("onERC721Received(address,address,uint256,bytes)"))）。
    // 如果返回值不正确，或者函数不存在、调用失败，转账都会回滚
    function onERC721Received(address, address, uint256, bytes calldata) external pure returns (bytes4) {
        return IERC721Receiver.onERC721Received.selector;
    }

    // 初始化,调用后实现合约自身就永远无法再被初始化，只能通过代理来执行 initialize
    /// @custom:oz-upgrades-unsafe-allow constructor
    constructor() {
        _disableInitializers();
    }

    function initialize(address _admin) external initializer {
        require(_admin != address(0), "invalid admin");
        admin = _admin;
    }

    // 获取管理员地址
    function getAdmin() external view returns (address) {
        return admin;
    }

    /**
     * start发起拍卖
     * @param seller 卖家地址
     * @param nftId  nft id（tokenId）
     * @param nft nft合约地址
     * @param startingPriceInDollar 拍卖起拍价
     * @param duration 拍卖时长
     * @param paymentToken 代币合约地址
     * @notice 普通用户无法自己发起挂单，必须由 admin 代发交易。这是当前设计
     */
    function start(
        address seller,
        uint256 nftId,
        address nft,
        uint256 startingPriceInDollar,
        uint256 duration,
        address paymentToken
    ) external onlyAdmin {
        // 卖家地址校验
        require(seller != address(0), "invalid seller");
        // nft合约地址校验
        require(nft != address(0), "Invalid NFT contract");
        // 拍卖持续时间校验
        require(duration >= 60, "duration not lt 1 min");
        // 支付代币地址校验,把 `paymentToken` 限定为 USDC,一旦 admin 配错（或代币本身可任意部署），拍卖会以毫无价值的代币成交，卖家损失真实 NFT。例如用部署 18 位精度的空气币 `WorthlessToken`
        require(paymentToken == 0x1c7D4B196Cb0C7B01d743Fbc6116a902379C7238, "invalid payment token");
        //
        IERC721 nftContract = IERC721(nft);
        // 验证 seller 是 NFT 所有者（admin 代挂单，详细校验以 seller 为准）
        require(nftContract.ownerOf(nftId) == seller, "Not the owner");

        // 验证 seller 已授权给本合约，为 safeTransferFrom 成功做保证
        require(
            nftContract.getApproved(nftId) == address(this) || nftContract.isApprovedForAll(seller, address(this)),
            "Marketplace not approved"
        );
        // 拍卖id自增
        auctionId++;
        uint256 id = auctionId;

        // 逐字段赋值，避免一次性构造 15 字段结构体导致栈过深
        Auction storage a = auctions[id];
        a.nft = IERC721(nft);
        a.nftId = nftId;
        a.seller = payable(seller);
        a.startingTime = block.timestamp;
        a.startingPriceInDollar = startingPriceInDollar;
        a.duration = duration;
        a.paymentToken = paymentToken;
        // 其余字段（end/highestBid/highestBidder 等）保持默认值 0/address(0)，无需显式赋值

        emit StartBid(id);

        // 从 seller 处安全地转移 NFT 到本合约，防止在拍卖结束前 NFT 被转走
        nftContract.safeTransferFrom(seller, address(this), nftId);
    }

    /**
     * 取消拍卖
     * @param _auctionId 拍卖ID
     */
    function cancel(uint256 _auctionId) external onlyAdmin {
        Auction storage auction = auctions[_auctionId];
        require(auction.startingTime > 0, "auction not started");
        require(!auction.end, "auction ended");
        require(auction.highestBidder == address(0), "auction has bids");
        auction.end = true;
        emit EndBid(_auctionId, auction.highestBidder, auction.highestBid);
        // 无出价，将 NFT 归还卖家，若使用safeTransferFrom，卖家为合约时，会失败，需要先approve，所以改为transferFrom
        auction.nft.transferFrom(address(this), auction.seller, auction.nftId);
    }

    /**
     * @dev 竞拍
     * @param _auctionId 拍卖ID
     * @param amount 报价数额，eth或者token数量
     * @notice ethBids 和 tokenBids 分别记录eth和token的报价
     * @notice 如果有eth报价，msg.value > 0，否则为token报价
     */
    function bid(uint256 _auctionId, uint256 amount) external payable nonReentrant {
        Auction storage auction = auctions[_auctionId];
        require(auction.seller != msg.sender, "seller cannot bid");
        // 想加价必须换地址；属设计取舍，没有这种要求可以去掉
        require(auction.highestBidder != msg.sender, "already highest bidder");
        require(auction.startingTime > 0, "auction not started");
        require(block.timestamp < auction.startingTime + auction.duration, "auction ended");
        require(!auction.end, "auction ended");
        // 如果有eth报价，msg.value > 0，否则为token报价
        // 报价方式
        uint256 bidMethod;
        // eth报价
        if (msg.value > 0) {
            bidMethod = 1;
            require(msg.value == amount, "amount mismatch eth");
            emit Bid(msg.sender, amount, bidMethod);
        } else {
            bidMethod = 2;
            emit Transfer(msg.sender, address(this), amount);
            emit Bid(msg.sender, amount, bidMethod);
            // 查询授权额度
            uint256 allowance = IERC20(auction.paymentToken).allowance(msg.sender, address(this));
            require(allowance >= amount, "bid amount too low");
            // =====================================bug修复逻辑======================//
            // 转账token给本合约
            // bool success = IERC20(auction.paymentToken).transferFrom(msg.sender, address(this), amount);
            // require(success, "token transfer failed");
            //==================================之前逻辑==============================//
            // =====================================bug修复=======================//
            // 1% 转账扣费的代币，`BIDDER1` 出价 `100e6` → 合约实际只收到 `99e6`（日志 `contract balance after bid: 99000000`），但 `tokenBids` 记 `100e6`；
            // 被 ETH 出价超越后 `BIDDER1` 提现 `100e6` → 余额不足 revert，**这笔出价永远取不回**；若合约里还托管着其他拍卖的同一代币，会被挪用来垫付。
            // 按余额差记账，或直接拒绝非标准代币
            IERC20 payToken = IERC20(auction.paymentToken);
            uint256 before = payToken.balanceOf(address(this));
            require(payToken.transferFrom(msg.sender, address(this), amount), "token transfer failed");
            require(payToken.balanceOf(address(this)) - before == amount, "fee-on-transfer not supported");
        }

        // 获取eth兑换usd价格和精度
        (uint256 ethOrTokenUsdPrice, uint8 ethOrTokenUsdPriceDecimals) = getPriceInDollarAndDecimals(bidMethod);
        uint8 ethOrTokenDecimals = bidMethod == 1 ? 18 : IERC20Metadata(auction.paymentToken).decimals();
        // 将eth或者token转换为usd
        // bidPrice报价金额USD
        uint256 bidPrice = _toUsd(amount, ethOrTokenDecimals, ethOrTokenUsdPrice, ethOrTokenUsdPriceDecimals);
        // 校验最低价和最高价
        require(bidPrice > auction.startingPriceInDollar, "below starting price");
        if (auction.highestBidder != address(0)) {
            require(bidPrice > auction.highestBidInDollar, "below highest bid");
            // 记录被超越者自己的原出价金额与原方式，供其退款；避免退成新出价金额或错用币种
            uint256 previousMethod = auction.highestBidMethod;
            uint256 previousBid = auction.highestBid;
            if (previousMethod == 1) {
                ethBids[_auctionId][auction.highestBidder] += previousBid;
            } else {
                tokenBids[_auctionId][auction.highestBidder] += previousBid;
            }
        }
        // 更新最高出价信息
        auction.highestBidder = msg.sender;
        auction.highestBidInDollar = bidPrice;
        auction.highestBidMethod = bidMethod;
        auction.highestBid = amount;
        // 更新竞价时的eth或token价格和精度
        auction.ethOrTokenUsdPrice = ethOrTokenUsdPrice;
        // auction.usdDecimals = usdDecimals;
        auction.ethOrTokenUsdPriceDecimals = ethOrTokenUsdPriceDecimals;
    }

    /**
     * @dev 结束拍卖
     * @param _auctionId 拍卖ID
     * @notice 结算改为拉取模式，让用户在withdraw结算资金，此处只转移NFT
     * @notice 若使用safeTransferFrom，卖家为合约时，会失败，需要先approve，所以改为transferFrom
     */
    function endBidding(uint256 _auctionId) external onlyAdmin {
        Auction storage auction = auctions[_auctionId];
        // 判断当前拍卖是否结束
        require(!auction.end && block.timestamp >= auction.startingTime + auction.duration, "Auction not ended");
        // 结束标记
        auction.end = true;

        if (auction.highestBidder != address(0)) {
            emit EndBid(_auctionId, auction.highestBidder, auction.highestBid);
            // 转移NFT给买家（竞价最高者）
            auction.nft.transferFrom(address(this), auction.highestBidder, auction.nftId);
        } else {
            emit EndBid(_auctionId, address(0), 0);
            // 没有人出价，拍卖流拍
            auction.nft.transferFrom(address(this), auction.seller, auction.nftId);
        }
    }

    /**
     * @dev 提款
     * @param _auctionId 拍卖ID
     * @notice 拉取模式，让用户在withdraw结算资金，包括卖家收取资金，在endBidding只转移了NFT
     */
    function withdraw(uint256 _auctionId) external virtual nonReentrant {
        Auction storage auction = auctions[_auctionId];
        // 当拍卖结束，管理员还未调用endBBinding时，这里把end改为true
        require(!auction.end && block.timestamp >= auction.startingTime + auction.duration, "Auction not ended");
        // 结束标记
        auction.end = true;
        // 卖家提现
        if (auction.seller == msg.sender) {
            require(!sellerSettled[_auctionId], "seller already settled");
            uint256 bidMethod = auction.highestBidMethod;
            uint256 bidAmount = auction.highestBid;
            require(bidAmount > 0, "bidAmount is zero");
            auction.highestBid = 0;
            sellerSettled[_auctionId] = true;
            if (bidMethod == 1) {
                (bool success,) = payable(msg.sender).call{value: bidAmount}("");
                require(success, " ETH transfer failed");
            } else {
                bool success = IERC20(auction.paymentToken).transfer(msg.sender, bidAmount);
                require(success, "token transfer failed");
            }
            // 卖家已结算，避免继续落入下方退款分支
            return;
        }
        // 最高竞价者与非最高竞价者：退回各自被超越时的原出价（ETH/token 分别处理）
        _refund(_auctionId, auction.paymentToken);
    }

    /**
     * @dev _refund withdraw调用，将调用方在该拍卖中被超越的 ETH 与 token 原出价分别退回
     * @param _auctionId 拍卖ID
     * @param paymentToken 代币合约地址
     * @notice 最高竞价者与非最高竞价者：退回各自被超越时的原出价（ETH/token 分别处理）
     */
    function _refund(uint256 _auctionId, address paymentToken) internal {
        uint256 ethAmount = ethBids[_auctionId][msg.sender];
        uint256 tokenAmount = tokenBids[_auctionId][msg.sender];
        require(ethAmount > 0 || tokenAmount > 0, "bidAmount is zero");

        if (ethAmount > 0) {
            // 先清零
            ethBids[_auctionId][msg.sender] = 0;
            emit Withdraw(msg.sender, ethAmount);
            emit Transfer(address(this), msg.sender, ethAmount);
            // 调用合约的call方法，将eth转给msg.sender
            (bool success,) = payable(msg.sender).call{value: ethAmount}("");
            require(success, " ETH transfer failed");
        }
        if (tokenAmount > 0) {
            // 先清零
            tokenBids[_auctionId][msg.sender] = 0;
            emit Withdraw(msg.sender, tokenAmount);
            emit Transfer(address(this), msg.sender, tokenAmount);
            // 调用合约的transfer方法，将token转给msg.sender
            bool success = IERC20(paymentToken).transfer(msg.sender, tokenAmount);
            require(success, "token transfer failed");
        }
    }

    /**
     * @dev 获取eth或token价格和精度
     * @param bidMethod 报价方式 1:eth 2:token
     * @return price 价格
     * @return decimals 精度
     */
    function getPriceInDollarAndDecimals(uint256 bidMethod) public view returns (uint256, uint8) {
        AggregatorV3Interface dataFeed;
        // ETH
        if (bidMethod == 1) {
            dataFeed = AggregatorV3Interface(ETH_USD_FEED);
        } else {
            // USDC
            dataFeed = AggregatorV3Interface(USDC_USD_FEED);
        }
        (uint80 roundId, int256 answer,, uint256 updatedAt, uint80 answeredInRound) = dataFeed.latestRoundData();
        // require(answer > 0, "invalid price");
        // require(updatedAt > 0 && block.timestamp - updatedAt <= 3600, "stale price");
        // - `roundId=0, answeredInRound=0, startedAt=0, updatedAt=now` 的价格被接受，不 revert（缺 `roundId > 0 && answeredInRound >= roundId`）；
        // - `updatedAt = now + 1` 时 `block.timestamp - updatedAt` 直接 panic `0x11`（算术下溢），不是可读错误；一旦出现时钟偏移/L2 排序器时间问题，所有 `bid` 都会以 panic 失败
        require(roundId > 0 && answeredInRound >= roundId, "incomplete round");
        require(updatedAt <= block.timestamp, "invalid updatedAt");
        return (uint256(answer), dataFeed.decimals());
    }

    /**
     * @dev 将eth或token转换为usd
     * @param amount 数额
     * @param amountDecimals 数额精度
     * @param price 价格
     * @param priceDecimals 价格精度
     * @return usd usd数额
     */
    function _toUsd(uint256 amount, uint8 amountDecimals, uint256 price, uint8 priceDecimals)
        internal
        pure
        returns (uint256)
    {
        uint256 scale = 10 ** uint256(amountDecimals);
        uint256 usd = (amount * price) / scale;
        if (priceDecimals > USD_DECIMALS) {
            usd /= 10 ** uint256(priceDecimals - USD_DECIMALS);
        } else if (priceDecimals < USD_DECIMALS) {
            usd *= 10 ** uint256(USD_DECIMALS - priceDecimals);
        }
        return usd;
    }

    /// @dev 以 ABI 编码字节返回拍卖信息，避免 public getter 一次性返回 14 字段导致栈溢出
    function getAuctionBytes(uint256 _auctionId) external view returns (bytes memory) {
        Auction storage a = auctions[_auctionId];
        return abi.encode(
            a.end,
            address(a.nft),
            a.nftId,
            a.seller,
            a.startingTime,
            a.highestBidder,
            a.startingPriceInDollar,
            a.duration,
            a.paymentToken,
            a.highestBid,
            a.highestBidMethod,
            a.highestBidInDollar,
            a.ethOrTokenUsdPrice,
            a.ethOrTokenUsdPriceDecimals
        );
    }

    function getVersion() external pure virtual returns (string memory) {
        return "MyNFTAuctionV1";
    }

    // 预留存储间隙，便于后续版本新增变量, 避免合约升级时，变量位置发生变化，导致数据丢失
    uint256[42] private __gap;
}
