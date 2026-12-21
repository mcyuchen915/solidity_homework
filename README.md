讨饭合约（BeggingContract）

一、任务目标
1、使用 Solidity 编写一个合约，允许用户向合约地址发送以太币。
2、记录每个捐赠者的地址和捐赠金额。
3、允许合约所有者提取所有捐赠的资金。
二、合约实现
合约包含以下功能：
全局变量：
1、donations的mapping 来记录每个捐赠者的捐赠金额。
2、donationList的address类型数组 来记录捐赠者
3、捐赠的开始时间和结束时间，部署时通过构造函数参数duration(捐赠持续时间(单位：秒)，比固定单位天控制更灵活)来初始化开始和结束时间
事件：
捐赠事件：Donation 事件，记录每次捐赠的地址和金额
函数：
1、donate 函数，用户向合约发送以太币，并记录捐赠信息。
2、withdraw 函数，合约所有者提取所有资金。
3、getDonation 函数，查询某个地址的捐赠金额。
4、getTop3Donors函数，捐赠排行榜：返回捐赠金额前3的地址及金额

测试网部署地址
Sepolia测试网：合约地址：0xd4aCA4F9230dAc8978DB14fc4A181B8488F0635A
测试截图：
1、部署成功截图
<img width="1169" height="520" alt="0681e484-2f41-49d1-9439-2354028ab542" src="https://github.com/user-attachments/assets/2ebcfc3d-78a0-481a-8d08-10283dcca440" />
2、donate函数截图
<img width="1231" height="495" alt="image" src="https://github.com/user-attachments/assets/f6d5d2dd-6688-48a3-8b27-5a647b8fd2c9" />
3、getDonation函数截图
<img width="1028" height="460" alt="image" src="https://github.com/user-attachments/assets/f70a82f3-6e66-4a5d-9fa0-9813d251b904" />
4、getTop3Donors函数
<img width="1305" height="496" alt="image" src="https://github.com/user-attachments/assets/28bf2df2-3ba1-4118-ac2f-ad163dbc6be3" />
5、withdraw函数
<img width="1124" height="494" alt="image" src="https://github.com/user-attachments/assets/44c38589-ec8e-4002-bc6f-02d30f77c384" />


一、MyNFT 合约：
    使用 ERC721 标准实现一个 NFT 合约。支持 NFT 的铸造mint和转移。
二、MyAuction拍卖合约：
    支持以下功能：
    1、开始拍卖(Bid函数)：普通用户无法自己发起挂单，必须由 admin 代发交易授权NFT拍卖，这是当前设计。
    2、开始拍卖：用户开始拍卖，持续时间(单位：秒)。出价：允许用户在拍卖时间内以 ERC20 或代币出价。
    3、结束拍卖：拍卖结束后，NFT 转移给出价最高者，资金转移给卖家。
    4、提现：允许卖家将资金转账到卖家地址。
    5、initialize函数，参数管理员地址
    MyAuctionV2升级合约功能：
    1、手续费按档位动态比例收费，函数setFeeTiers，参数FeeTier[]费率数组,例如[(10000000000,500),(100000000000,300),(115792089237316195423570985008687907853269984665640564039457584007913129639935,150)]，uint256 fallbackBps兜底费率
    2、增加手续费上限MAX_FEE_BPS = 10%
    3、设置手续费接收地址，函数setFeeRecipient，默认合约管理员地址，可以通过此函数修改
    4、initializeV2函数，参数兜底手续费费率，300表示3%，上限10%
    5、重写withdraw函数，增加手续费，卖家提现时，把手续费记为待领，避免接收方无法接收ETH时阻塞卖家结算
    6、withdrawFee函数，卖家领取手续费（pull模式）
三、价格计算：
    使用 Chainlink 的 feedData 预言机，获取 ERC20 和以太坊到美元的价格。
    在拍卖合约中，将出价金额转换为美元，实现ETH兑UDC和USDC兑换USD价格
四、透明代理升级
    1、MyNFTAuction通过透明代理可以升级为MyNFTAuctionV2合约
    2、MyNFTAuctionV2合约中增加了新的功能：手续费按档位动态比例收费

项目结构
1、src目录：合约代码，homework01中6个算法合约，homework02中是讨饭合约，homework03中是MyNFT、MyAuction、MyAuctionV2合约
2、scripts目录：部署脚本
3、test目录：测试脚本
4、.env 环境变量配置文件，需要配置测试网地址：SEPOLIA_RPC_URL，私钥：SEPOLIA_PRIVATE_KEY，合约管理员地址：OWNER_ADDRESS，代理地址：PROXY_ADDRESS（代理地址在MyNFTAuction部署后，打印获取）
5、foundry.toml：foundey配置
6、lib目录：依赖库
7、remapping.txt：remapping配置，可通过命令：forge remappings > remappings.txt，该命令让 Forge 自动扫描项目依赖并推断路径映射，将结果写入 remappings.txt，前提是项目中已经forge install安装了依赖，要安装的依赖可通过gitmodules和foundry.lock查看，生成后可添加修改规则

部署步骤：
    1、部署MyNFT合约，参数NFT_NAME，NFT_SYMBOL，部署成功获得MyNFT合约地址
    2、部署MyAuction合约，部署成功获得MyNFT合约地址
    3、透明代理部署，初始化initialize，参数管理员owner，获取proxy代理地址
    3、升级MyAuction合约，部署MyAuctionV2合约，参数proxy地址，初始化initializeV2，参数兜底手续费费率，300表示3%，上限10%

部署地址：
    测试网的合约地址
    1、MyNFT地址：0x3a449097CFccB4A6FB273c9d6C2044deFCB1ab10
    2、MyNFTAuction地址：0x26fcfA6C784e30e6D0606C16A5730b9437788F67
    3、MyNFTAuctionV2地址：0xc4bd05204D5DE73F4Aa10f530F8caaB652DB8033

运行测试：
    forge test 全部测试
    仅运行拍卖合约测试：
    forge test --match-path 'test/homework03/MyNFTAuction.t.sol'
    运行全部 homework03 测试：
    forge test --match-path 'test/homework03/*.sol'

测试报告，包括测试覆盖率和测试结果
1、测试覆盖率截图：运行 forge coverage查看，截图 images/coverage-report.png，覆盖率lcov.info
2、测试结果报告：test-report.md  运行forge test --md -vv > test-report.md


    
    


