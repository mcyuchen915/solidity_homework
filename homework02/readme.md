编写一个讨饭合约

一、任务目标
1、使用 Solidity 编写一个合约，允许用户向合约地址发送以太币。
2、记录每个捐赠者的地址和捐赠金额。
3、允许合约所有者提取所有捐赠的资金。
二、合约实现
合约包含以下功能：
全局变量：
1、 donations的mapping 来记录每个捐赠者的捐赠金额。
2、 donationList的address类型数组 来记录捐赠者
3、捐赠的开始时间和结束时间，部署时通过构造函数参数duration(持续时间)来初始化开始和结束时间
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



