import 'dart:io';

import 'package:PiliPlus/models/common/account_type.dart';
import 'package:PiliPlus/utils/accounts/account.dart';
import 'package:PiliPlus/utils/accounts/account_adapter.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

/// duo-2.2.1-8 及以前的写法：没有第 5 个字段（登录信息的过期时间）
class _OldAdapter extends TypeAdapter<LoginAccount> {
  @override
  int get typeId => 9;

  @override
  LoginAccount read(BinaryReader reader) {
    final fields = <int, dynamic>{
      for (int i = reader.readByte(); i > 0; i--)
        reader.readByte(): reader.read(),
    };
    return LoginAccount(
      cookieJar: fields[0] as DefaultCookieJar,
      accessKey: fields[1] as String?,
      refresh: fields[2] as String?,
      type: (fields[3] as List?)?.cast<AccountType>().toSet(),
      buvid: fields[4] as String?,
    );
  }

  @override
  void write(BinaryWriter writer, LoginAccount obj) => writer
    ..writeByte(5)
    ..writeByte(0)
    ..write(obj.cookieJar)
    ..writeByte(1)
    ..write(obj.accessKey)
    ..writeByte(2)
    ..write(obj.refresh)
    ..writeByte(3)
    ..write(obj.type.toList())
    ..writeByte(4)
    ..write(obj.buvid);
}

LoginAccount _account({int? expiresIn}) => LoginAccount(
  cookieJar: BiliCookieJar.fromJson({'DedeUserID': '123', 'bili_jct': 'csrf'}),
  accessKey: 'access-key',
  refresh: 'refresh-token',
  type: {AccountType.main, AccountType.video},
  buvid: 'buvid',
  expiresIn: expiresIn,
);

void _expectSame(LoginAccount account) {
  expect(account.mid, 123);
  expect(account.csrf, 'csrf');
  expect(account.accessKey, 'access-key');
  expect(account.refresh, 'refresh-token');
  expect(account.type, {AccountType.main, AccountType.video});
  expect(account.buvid, 'buvid');
}

/// 更新或退回版本后，已登录的账号不能丢
void main() {
  late Directory dir;

  setUpAll(() async {
    dir = await Directory.systemTemp.createTemp('account_storage_test');
    Hive.init(dir.path);
    GStorage.regAdapter();
    GStorage.setting = await Hive.openBox('setting');
    GStorage.localCache = await Hive.openBox('localCache');
  });

  tearDownAll(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  /// 用 [from] 写进文件，再用 [to] 读出来
  Future<LoginAccount> reopen(
    LoginAccount account, {
    required TypeAdapter<LoginAccount> from,
    required TypeAdapter<LoginAccount> to,
  }) async {
    Hive.registerAdapter(from, override: true);
    var box = await Hive.openBox<LoginAccount>('account');
    await box.put('123', account);
    await box.close();
    Hive.registerAdapter(to, override: true);
    box = await Hive.openBox<LoginAccount>('account');
    final res = box.get('123')!;
    await box.deleteFromDisk();
    return res;
  }

  test('旧版本存的账号，更新后照常读出', () async {
    final account = await reopen(
      _account(),
      from: _OldAdapter(),
      to: LoginAccountAdapter(),
    );
    _expectSame(account);
    expect(account.expiresIn, isNull);
  });

  test('新版本存的账号带过期时间，退回旧版本也能读', () async {
    final account = await reopen(
      _account(expiresIn: 1800000000),
      from: LoginAccountAdapter(),
      to: LoginAccountAdapter(),
    );
    _expectSame(account);
    expect(account.expiresIn, 1800000000);

    _expectSame(
      await reopen(
        _account(expiresIn: 1800000000),
        from: LoginAccountAdapter(),
        to: _OldAdapter(),
      ),
    );
  });

  test('以前导出的登录信息没有过期时间，照常导入', () {
    final json = _account().toJson()..remove('expires_in');
    _expectSame(LoginAccount.fromJson(json));
    expect(LoginAccount.fromJson(json).expiresIn, isNull);
  });
}
