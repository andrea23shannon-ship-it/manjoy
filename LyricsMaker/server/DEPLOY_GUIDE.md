# 歌词制作器 v2 Cloud - 部署指南

## 服务器信息
- IP: 120.25.174.142
- OS: Ubuntu 24.04
- 端口: 9090

## 一键部署（在Mac终端执行）

### 第1步：上传文件到服务器
```bash
# 在 LyricsMaker/server/ 目录下执行
cd ~/歌词系统/LyricsMaker/server/
scp app.py index.html deploy.sh root@120.25.174.142:/tmp/
```

### 第2步：SSH到服务器执行部署脚本
```bash
ssh root@120.25.174.142 "bash /tmp/deploy.sh"
```

### 第3步：开放9090端口（阿里云安全组）
1. 登录阿里云控制台 → ECS → 安全组
2. 配置规则 → 入方向 → 添加规则
3. 端口范围: 9090/9090, 协议: TCP, 授权对象: 0.0.0.0/0

### 第4步：验证部署
```bash
curl http://120.25.174.142:9090/api/health
```

## 迁移现有歌词库
如果Mac本地有歌词库，在Mac设置中点击"上传到云端"即可批量同步。

## 管理命令（SSH到服务器后）
```bash
# 查看服务状态
systemctl status lyricmaker

# 重启服务
systemctl restart lyricmaker

# 查看实时日志
journalctl -u lyricmaker -f

# 歌词库位置
ls /opt/lyricmaker/library/
```
