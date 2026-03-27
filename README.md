# iperf3_Linux
基于iperf3使用deepseek生成适用于Linux系统的全面内网检查脚本
本脚本由小黑盒盒友“超重的小哆啦”使用deepseek生成

适用于飞牛OS或其他Linux

教程：

最终版教程：内网性能测试脚本使用指南（零基础小白版）

本教程将引导您从开机到完成测试，并下载结果。我们已将所有可能遇到的坑（换行符问题、分组显示错误、连接拒绝等）都提前说明并给出解决方案。请耐心按步骤操作。

📦 准备工作

1. 硬件与网络

三台设备（均在同一个局域网）：

SSH 指令机：您面前的电脑（Windows / Mac / Linux）

客户端：运行测试脚本的机器（飞牛 OS 或其他 Linux）

服务端：接收测试流量的机器（需运行 iperf3 -s）

记录 IP 地址

2. 软件准备

客户端：确保 SSH 服务已开启。

服务端：确保已安装 iperf3 并启动服务端。

在服务端终端执行 iperf3 -s 并保持窗口打开（不要关闭）。

🖥️ 第一步：从 SSH 指令机登录客户端

在您的电脑上打开 命令提示符（CMD） 或 PowerShell。

按 Win + R，输入 cmd 回车。

输入 SSH 命令登录客户端（将 用户名 和 客户端IP 替换为实际值）：

ssh 用户名@客户端IP

例如：ssh LanPangZi@192.168.30.205

首次连接会提示确认指纹，输入 yes 回车。

输入客户端用户的密码（输入时不显示，直接输入后回车）。

登录成功后，提示符变为 用户名@主机名:~$。

📁 第二步：传输脚本到客户端

方法一：在 SSH 指令机的新终端窗口中使用 scp（推荐）

保持 SSH 窗口不关，再打开一个 命令提示符（新窗口）。

切换到脚本所在目录（例如桌面，就是文件在那个文件夹里，可以看文件的属性）：

cd C:\Users\你的用户名\Desktop

执行 scp 命令上传脚本：

scp network_test.sh 用户名@客户端IP:~

例如：scp network_test.sh LanPangZi@192.168.30.205:~

输入客户端密码，等待传输完成。

方法二：在客户端直接用 wget 下载

脚本已放在网上，可以在客户端执行：

wget -O network_test.sh https://raw.githubusercontent.com/LanPangZiDuoLa/iperf3_Linux/refs/heads/main/network_test.sh

⚙️ 第三步：在客户端准备脚本

1. 检查脚本是否存在

ls -l network_test.sh

如果显示 No such file or directory，请确认传输路径是否正确。

2. 处理 Windows 换行符问题（重要！）

由于脚本在 Windows 下编辑，会带有 CRLF 换行符，导致 Linux 无法执行。

解决方法（任选其一）：

使用 dos2unix（推荐）在客户端ssh输入下面两行代码：

sudo apt update && sudo apt install dos2unix -y

dos2unix network_test.sh

使用 sed（无需安装）：

sed -i 's/\r$//' network_test.sh

验证格式：

file network_test.sh

输出应包含 Bash script, ASCII text executable，没有 CRLF 字样。

3. 赋予执行权限

chmod +x network_test.sh

🚀 第四步：运行脚本

1. 启动脚本

./network_test.sh

2. 处理依赖

脚本会自动检测 iperf3、jq、bc 是否安装。若缺失，会询问是否安装。

输入 y 并回车，然后输入客户端用户的 sudo 密码（安装软件需要）。

等待安装完成。

3. 选择服务端模式

请选择服务端模式：

  1) 传统模式（服务端在远程机器，本机作为客户端）

  2) 本机作为服务端并执行测试（自测模式）

  3) 本机作为服务端但不执行测试（仅启动服务端）

通常选 1（服务端是另一台机器）。

若您想在本机测试本机（环回），选 2。

4. 输入 IP 地址

按提示输入服务端 IP（即运行 iperf3 -s 的机器 IP）。

输入客户端 IP（本机 IP），可直接回车自动获取。

5. 配置巨型帧（可选）

如果您不确定网络是否支持巨型帧（MTU>1500），输入 n 跳过。

6. 测试项目选择

此时会出现分组选择界面，您会看到类似：

TCP基础: 已选 2 / 2 项, 预估 6分钟 10秒

TCP并发: 已选 12 / 12 项, 预估 41分钟 0秒
...
直接输入 ok 开始全量测试（推荐）。

若只想测部分分组，可以输入分组名称（如 TCP基础）切换全选/全不选，或输入数字编号（如 0 1 2）单独选择。

输入 list 查看所有测试项及编号，输入 help 查看名词解释。

7. 确认测试计划

脚本会显示总测试项数和预计总时长。确认服务端已运行 iperf3 -s 后，输入 y 开始测试。

📊 第五步：测试进行中与结果查看

每个测试开始前会显示进度和剩余时间。

测试完成后会自动显示结果汇总（中文）。

脚本会询问是否删除临时文件。

若选择 n，可打包并通过 scp 导出到另一台机器。

⬇️ 第六步：下载结果到 SSH 指令机

方法一：直接在脚本中打包并 scp（推荐）

在脚本询问“是否将日志打包并准备提取到 SSH 指令机？”时，输入 y，然后按提示输入您的 SSH 指令机 的用户名、IP 和路径，脚本会自动将结果传输过去。

方法二：手动打包并 scp

在客户端执行打包：

tar -czf test_results.tar.gz iperf3_temp_*

在您的电脑（新终端）执行 scp 下载：

scp 用户名@客户端IP:~/test_results.tar.gz .

输入客户端密码即可。

解压查看结果：

tar -xzf test_results.tar.gz

cat result_summary.txt




⚠️ 常见问题与注意事项（我们踩过的坑）

问题现象	原因	解决方法

-bash: ./network_test.sh: cannot execute: required file not found	Windows 换行符（CRLF）	使用 dos2unix 或 sed 转换

测试选择界面分组显示负数（如 -64 项）	分组索引范围错误	已在新版脚本中修正，无需处理

iperf3 -c 提示 Connection refused	服务端未启动 iperf3 -s	在服务端执行 iperf3 -s 并保持

测试结果吞吐量为 0	防火墙阻止 5201 端口	在服务端放行端口（sudo ufw allow 5201/tcp）

脚本提示 jq: command not found	jq 未安装	脚本会自动安装，或手动 sudo apt install jq

单位转换显示 N/A	bc 未安装	脚本会自动安装，或手动 sudo apt install bc

scp 传输时提示 No such file	路径错误	确认客户端 IP 和用户名正确，且文件在用户家目录

SSH 登录时提示 Connection refused	客户端 SSH 服务未开启	在客户端执行 sudo systemctl start ssh

测试中途想停止	正常中断	按 Ctrl+C，脚本会自动清理临时文件




🎉 结束语
恭喜！您已成功完成内网性能测试。所有测试结果已保存，可随时查阅。如果后续需要重新测试，再次运行 ./network_test.sh 即可。

本教程已覆盖从开机到下载的全部流程，并解决了我们遇到的所有麻烦。如有其他问题，欢迎反馈。



