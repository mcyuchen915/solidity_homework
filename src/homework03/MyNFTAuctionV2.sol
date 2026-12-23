// SPDX-License-Identifier: MIT
pragma solidity 0.8.34;

import "@openzeppelin/contracts/token/ERC721/ERC721.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import {MyNFTAuction} from "./MyNFTAuction.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

contract MyNFTAuctionV2 is MyNFTAuction {
    using Math for uint256;

    /*==================新增手续费功能=====================*/
    uint256 public constant MAX_FEE_BPS = 1000; // 硬顶 10%，（基点，10000 = 100%）
    uint256 public constant MAX_TIERS = 5; // 档位数量上限

    // 基于金额区间的阶梯费率（单位：基点 BPS，100 = 1%），例如：<1 ETH 收 5%，1-10 ETH 收 3%，>10 ETH 收 1.5%）。
    struct FeeTier {
        uint256 maxUsdValue; // 该档位成交价上限（不含），单位 wei
        uint256 feeBps; // 该档位费率，基点（100 = 1%）
    }
    // 手续费档位
    FeeTier[] public feeTiers;
    // 兜底费率，初始化函数设置
    uint256 public fallbackFeeBps;

    // 手续费接收地址
    address public feeRecipient;
    // 待领取手续费：接收者 => 待领ETH金额
    mapping(address => uint256) public pendingEthFee;
    // 待领取手续费：接收者 => 代币地址 => 待领token金额
    mapping(address => mapping(address => uint256)) public pendingTokenFee;

    // 兜底费率更新事件
    event FallbackFeeBpsUpdated(uint256 oldBps, uint256 newBps);
    // 手续费档位更新事件
    event FeeTiersUpdated(uint256 tierCount, uint256 fallbackBps);
    // 手续费接收地址更新事件
    event FeeRecipientUpdated(address indexed oldRecipient, address indexed newRecipient);
    // 手续费计入待领事件
    event FeeAccrued(address indexed recipient, address indexed token, uint256 amount);
    // 手续费领取事件
    event FeeWithdrawn(address indexed recipient, address indexed token, uint256 amount);

    // 初始化,调用后实现合约自身就永远无法再被初始化，只能通过代理来执行 initialize
    /// @custom:oz-upgrades-unsafe-allow constructor
    constructor() {
        _disableInitializers();
    }

    /// V2 初始化：仅设置新增变量，不重复调用父合约 initializer
    function initializeV2(uint256 feeBps) external reinitializer(2) {
        require(feeBps > 0 && feeBps <= MAX_FEE_BPS, "feeBps too high");
        uint256 oldBps = fallbackFeeBps;
        fallbackFeeBps = feeBps;
        // 默认手续费接收地址为admin,admin可以通过 setFeeRecipient 方法设置新的接收地址
        feeRecipient = admin;
        emit FallbackFeeBpsUpdated(oldBps, feeBps);
        emit FeeRecipientUpdated(address(0), msg.sender);
    }

    /**
     * @dev 重写体现函数，加入动态手续费逻辑
     * @param _auctionId 拍卖ID
     * @notice 扣手续费进行结算
     */
    function withdraw(uint256 _auctionId) external override nonReentrant {
        Auction storage auction = auctions[_auctionId];
        // 结束才能提款
        require(block.timestamp >= auction.startingTime + auction.duration, "Auction not ended");
        require(auction.end, "auction not ended");
        // 卖家提现
        if (auction.seller == msg.sender) {
            _settleSeller(_auctionId, auction);
            return;
        }
        // 最高竞价者与非最高竞价者：退回各自被超越时的原出价（ETH/token 分别处理）
        _refund(_auctionId, auction.paymentToken);
    }

    /// @dev 卖家结算：将手续费记为待领并把净额转给卖家，拆分以降低栈深度
    function _settleSeller(uint256 _auctionId, Auction storage auction) internal {
        require(feeRecipient != address(0), "feeRecipient not set");
        require(!sellerSettled[_auctionId], "seller already settled");
        uint256 bidMethod = auction.highestBidMethod;
        require(auction.highestBidInDollar > 0 && auction.highestBid > 0, "highestBid is 0");
        sellerSettled[_auctionId] = true;

        (uint256 feeAmount, uint256 sellerAmount) = _computeSellerAmounts(auction, bidMethod);
        auction.highestBid = 0;
        auction.highestBidInDollar = 0;
        emit Withdraw(msg.sender, sellerAmount);
        if (bidMethod == 1) {
            // 手续费记为待领，避免接收方无法接收ETH时阻塞卖家结算
            pendingEthFee[feeRecipient] += feeAmount;
            emit FeeAccrued(feeRecipient, address(0), feeAmount);
            emit Transfer(address(this), feeRecipient, feeAmount);
            emit Transfer(address(this), msg.sender, sellerAmount);
            (bool successSeller,) = payable(msg.sender).call{value: sellerAmount}("");
            require(successSeller, "Transfer seller failed");
        } else {
            // 手续费记为待领，接收方后续自行领取
            pendingTokenFee[feeRecipient][auction.paymentToken] += feeAmount;
            emit FeeAccrued(feeRecipient, auction.paymentToken, feeAmount);
            emit Transfer(address(this), feeRecipient, feeAmount);
            emit Transfer(address(this), msg.sender, sellerAmount);
            bool successSeller = IERC20(auction.paymentToken).transfer(msg.sender, sellerAmount);
            require(successSeller, "token transfer failed");
        }
    }

    /// @dev 计算卖家净额与手续费金额
    function _computeSellerAmounts(Auction storage auction, uint256 bidMethod)
        internal
        view
        returns (uint256 feeAmount, uint256 sellerAmount)
    {
        uint256 dynamicFeeBps = _getDynamicFeeBps(auction.highestBidInDollar);
        uint256 feeUSDAmount = auction.highestBidInDollar.mulDiv(dynamicFeeBps, 10000);
        uint8 ethOrTokenDecimals = bidMethod == 1 ? 18 : IERC20Metadata(auction.paymentToken).decimals();
        // feeUSDAmount 来自 highestBidInDollar，精度为 8（与 USD_DECIMALS 一致）
        if (bidMethod == 1) {
            feeAmount = _usdToEth(
                feeUSDAmount, 8, auction.ethOrTokenUsdPrice, ethOrTokenDecimals, auction.ethOrTokenUsdPriceDecimals
            );
        } else {
            feeAmount = _usdToToken(
                feeUSDAmount, 8, auction.ethOrTokenUsdPrice, ethOrTokenDecimals, auction.ethOrTokenUsdPriceDecimals
            );
        }
        sellerAmount = auction.highestBid - feeAmount;
    }

    /**
     * @dev 手续费接收方自行领取累计的 ETH 与 token 手续费（pull 模式）
     * @param token 地址；address(0) 表示领取 ETH
     */
    function withdrawFee(address token) external nonReentrant {
        uint256 amount;
        if (token == address(0)) {
            amount = pendingEthFee[msg.sender];
            require(amount > 0, "no pending fee");
            pendingEthFee[msg.sender] = 0;
            emit FeeWithdrawn(msg.sender, address(0), amount);
            (bool success,) = payable(msg.sender).call{value: amount}("");
            require(success, "ETH transfer failed");
        } else {
            amount = pendingTokenFee[msg.sender][token];
            require(amount > 0, "no pending fee");
            pendingTokenFee[msg.sender][token] = 0;
            emit FeeWithdrawn(msg.sender, token, amount);
            bool success = IERC20(token).transfer(msg.sender, amount);
            require(success, "token transfer failed");
        }
    }

    /**
     * @dev USD 数量转 ETH 数量
     * @param usdAmount USD 数量，按 usdDecimals 缩放
     * @param usdDecimals USD 精度，如 6或者8
     * @param ethUsdPrice ETH 精度，通常18
     * @param ethDecimals ETH->USD 价格，按 ethUsdDecimals 缩放
     * @param ethUsdDecimals 价格馈送精度，通常
     */
    function _usdToEth(
        uint256 usdAmount,
        uint256 usdDecimals,
        uint256 ethUsdPrice,
        uint256 ethDecimals,
        uint256 ethUsdDecimals
    ) internal pure returns (uint256) {
        // 目标：ethAmount = usdAmount * 10^ethUsdDecimals * 10^ethDecimals
        //                    / (10^usdDecimals * ethUsdPrice)
        //
        // 先约分：scaleExp = ethUsdDecimals + ethDecimals - usdDecimals
        // 若 scaleExp >= 0，用一次 mulDiv 完成，只舍入一次，精度最好。

        uint256 numeratorExp = ethUsdDecimals + ethDecimals;
        uint256 denominatorExp = usdDecimals;

        if (numeratorExp >= denominatorExp) {
            uint256 scale = 10 ** (numeratorExp - denominatorExp);
            return usdAmount.mulDiv(scale, ethUsdPrice); // 默认 Floor
        } else {
            // 极端精度配置：ethUsdDecimals + ethDecimals < usdDecimals
            // 先除后乘，分两步 mulDiv
            uint256 step1 = usdAmount.mulDiv(10 ** ethUsdDecimals, ethUsdPrice);
            return step1.mulDiv(10 ** ethDecimals, 10 ** denominatorExp);
        }
    }

    /**
     * @dev usd 转 token
     * @param usdAmount USD 数量，按 usdDecimals 缩放
     * @param usdDecimals USD 精度，如 6
     * @param tokenDecimals Token 精度，通常6或8
     * @param tokenUsdPrice Token->USD 价格，按 tokenUsdDecimals 缩放
     * @param tokenUsdDecimals 价格馈送精度，通常 8
     */
    function _usdToToken(
        uint256 usdAmount,
        uint256 usdDecimals,
        uint256 tokenUsdPrice,
        uint256 tokenDecimals,
        uint256 tokenUsdDecimals
    ) internal pure returns (uint256) {
        // 目标：tokenAmount = usdAmount * 10^tokenUsdDecimals * 10^tokenDecimals / (10^usdDecimals * tokenUsdPrice)
        // 与 _usdToEth 完全同构，只是把 ethDecimals/ethUsdDecimals 换成 tokenDecimals/tokenUsdDecimals。

        uint256 numeratorExp = tokenUsdDecimals + tokenDecimals;
        uint256 denominatorExp = usdDecimals;

        if (numeratorExp >= denominatorExp) {
            uint256 scale = 10 ** (numeratorExp - denominatorExp);
            return usdAmount.mulDiv(scale, tokenUsdPrice);
        } else {
            uint256 step1 = usdAmount.mulDiv(10 ** tokenUsdDecimals, tokenUsdPrice);
            return step1.mulDiv(10 ** tokenDecimals, 10 ** denominatorExp);
        }
    }

    function getVersion() external pure override returns (string memory) {
        return "MyNFTAuctionV2";
    }

    // 获取手续费接收地址
    function getFeeRecipient() external view returns (address) {
        return feeRecipient;
    }

    //  设置手续费接收地址
    function setFeeRecipient(address _feeRecipient) external onlyAdmin {
        require(_feeRecipient != address(0), "feeRecipient is zero address");
        address oldRecipient = feeRecipient;
        feeRecipient = _feeRecipient;
        emit FeeRecipientUpdated(oldRecipient, _feeRecipient);
    }

    /*==================新增手续费功能=====================*/
    /*
    示例档位：< 100 USD → 5%，< 1000 USD → 3%，≥ 1000 USD → 1.5%。对应 maxUsdValue 为 100e8、1000e8、type(uint256).max。
    cast send $PROXY_ADDRESS "setFeeTiers((uint256,uint256)[],uint256)" \
    "[(10000000000,500),(100000000000,300),(115792089237316195423570985008687907853269984665640564039457584007913129639935,150)]" \
    --rpc-url $SEPOLIA_RPC_URL --private-key $PRIVATE_KEY
    这组数值的含义是：
    成交价 < 100 * 1e8 → 5%（500 bps）;
    100 * 1e8 ≤ 成交价 < 1000 * 1e8 → 3%（300 bps）;
    成交价 ≥ 1000 * 1e8 → 1.5%（150 bps）;
    ≥ 1000 USD	不写入档位表，由 fallbackFeeBps 承接	150（1.5%）
    */
    // 设置手续费档位和兜底费率
    function setFeeTiers(FeeTier[] calldata tiers, uint256 fallbackBps) external onlyAdmin {
        require(tiers.length <= MAX_TIERS && tiers.length > 0, "too many tiers");
        require(fallbackBps > 0 && fallbackBps <= MAX_FEE_BPS, "fallback too high");
        // 设置手续费接收地址
        require(feeRecipient != address(0), "feeRecipient not set");
        delete feeTiers;

        uint256 prevMax = 0;
        for (uint256 i = 0; i < tiers.length; i++) {
            require(tiers[i].feeBps <= MAX_FEE_BPS, "fee too high");
            require(tiers[i].maxUsdValue > prevMax, "not strictly ascending");
            feeTiers.push(tiers[i]);
            prevMax = tiers[i].maxUsdValue;
        }
        uint256 oldBps = fallbackFeeBps;
        fallbackFeeBps = fallbackBps;
        emit FallbackFeeBpsUpdated(oldBps, fallbackBps);
        emit FeeTiersUpdated(tiers.length, fallbackBps);
    }

    // 获取动态费率
    function _getDynamicFeeBps(uint256 amount) internal view returns (uint256) {
        uint256 usdValue = amount;
        for (uint256 i = 0; i < feeTiers.length; i++) {
            if (usdValue < feeTiers[i].maxUsdValue) {
                return feeTiers[i].feeBps;
            }
        }
        // 如果没有命中任何档位，则使用兜底费率
        return fallbackFeeBps;
    }

    // 预留存储间隙，便于后续版本新增变量, 避免合约升级时，变量位置发生变化，导致数据丢失，当前合约加上_gap共占用6个
    uint256[44] private __gap;
}
