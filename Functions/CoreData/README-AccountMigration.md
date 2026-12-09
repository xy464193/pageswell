# 帐号数据迁移

`Model 5` 在旧实体上只增加可选字段和关系，供 Core Data 轻量迁移使用。启动完成持久化存储加载后，`RRAccountStore` 创建固定 ID 的本地帐号，并把尚无帐号的源和文件夹关联到它。重复启动不重复创建帐号。`Model 6` 新增待回写动作实体，离线修改已读/收藏时与文章一起提交。

不得删除或重建用户的 `Model.sqlite` 来处理迁移错误。添加远程服务时，凭据只存 Keychain，Core Data 只保存服务类型、显示名和不含凭据的地址。

回归检查可先用 `xcrun momc` 分别把相邻模型版本编译成 `.mom`，再运行 `swift replica/tests/ModelMigrationCheck.swift /path/to/old.mom /path/to/new.mom`。脚本只使用临时 SQLite；真机用户库不参与测试。
