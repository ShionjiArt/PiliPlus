import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:PiliPlus/http/api.dart';
import 'package:PiliPlus/http/init.dart';
import 'package:PiliPlus/http/login.dart';
import 'package:PiliPlus/models/common/account_type.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/accounts/account.dart';
import 'package:PiliPlus/utils/accounts/account_manager/account_mgr.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:dio/dio.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';

/// 假的服务器，不发网络请求
class _Server implements HttpClientAdapter {
  final requests = <RequestOptions>[];

  /// 每个接口的回复，抛出异常表示没收到回复
  final answers = <String, Object? Function()>{};
  Map<String, List<String>> headers = {};

  Iterable<RequestOptions> of(String path) =>
      requests.where((e) => e.path == path);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    final answer = answers[options.path]?.call() ?? const {'code': -1};
    return ResponseBody.fromString(
      jsonEncode(answer),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
        ...headers,
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

String? _cookie(Account account, String name) =>
    account.cookieJar.domainCookies['bilibili.com']?['/']?[name]?.cookie.value;

LoginAccount _account(
  int mid, {
  Set<AccountType>? type,
  String? accessKey = 'old-key',
  int? expiresIn,
}) => LoginAccount(
  cookieJar: BiliCookieJar.fromJson({
    'DedeUserID': '$mid',
    'SESSDATA': 'old-$mid',
    'bili_jct': 'old-csrf',
  }),
  accessKey: accessKey,
  refresh: accessKey == null ? null : 'old-refresh',
  type: type,
  buvid: 'buvid',
  expiresIn: expiresIn,
);

void main() {
  late Directory dir;
  late _Server server;
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    dir = await Directory.systemTemp.createTemp('account_login_test');
    Hive.init(dir.path);
    GStorage.regAdapter();
    GStorage.setting = await Hive.openBox('setting');
    GStorage.localCache = await Hive.openBox('localCache');
    // 和默认一样会自动重试，只是不等那么久
    await GStorage.setting.put(SettingBoxKey.retryDelay, 1);
    Accounts.account = await Hive.openBox<LoginAccount>('account');
    Request();
    Request.dio
      ..httpClientAdapter = _Server()
      ..interceptors.add(AccountManager());
  });

  tearDownAll(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  setUp(() async {
    Request.dio.httpClientAdapter = server = _Server();
    await Accounts.account.clear();
    Accounts.accountMode.fillRange(
      0,
      AccountType.values.length,
      AnonymousAccount(),
    );
    await AnonymousAccount().delete();
    server.requests.clear();
  });

  Future<LoginAccount> addMain(LoginAccount account) async {
    await account.onChange();
    for (final type in account.type) {
      Accounts.accountMode[type.index] = account;
    }
    return account;
  }

  group('登录另一个账号', () {
    test('短信验证和换取 cookie 的回复不会存进当前主账号', () async {
      final main = await addMain(_account(1, type: {AccountType.main}));
      server.headers = {
        'set-cookie': [
          'SESSDATA=new-2; Path=/; Domain=bilibili.com',
          'DedeUserID=2; Path=/; Domain=bilibili.com',
        ],
      };
      await LoginHttp.safeCenterSecVerify(
        verifyType: 'sms',
        tmpCode: '',
        captchaKey: '',
        code: '',
      );
      final res = await LoginHttp.webExchangeCookie(
        source: '',
        code: '',
        goUrl: '',
      );

      expect(res['cookies'], {'SESSDATA': 'new-2', 'DedeUserID': '2'});
      expect(_cookie(main, 'SESSDATA'), 'old-1');
      expect(_cookie(main, 'DedeUserID'), '1');
      final saved = Accounts.account.get('1')!;
      expect(_cookie(saved, 'SESSDATA'), 'old-1');
    });

    test('新账号不影响已经登录的账号', () async {
      final main = await addMain(_account(1, type: {...AccountType.values}));
      final added = _account(2);
      await Accounts.addLogin(added);
      expect(Accounts.main, same(main));
      expect(main.type, {...AccountType.values});
      expect(added.type, isEmpty);
      expect(Accounts.account.keys, ['1', '2']);
      // 不用重启就有
      expect(_cookie(added, 'buvid3'), isNotEmpty);
    });
  });

  testWidgets('请求失败的提示里不显示登录密钥', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        builder: FlutterSmartDialog.init(),
        home: const Scaffold(),
      ),
    );
    AccountManager.toast(
      DioException.connectionTimeout(
        timeout: Duration.zero,
        requestOptions: RequestOptions(
          path: Api.recommendListApp,
          queryParameters: {'access_key': 'secret'},
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining(Api.recommendListApp), findsOne);
    expect(find.textContaining('secret'), findsNothing);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
  });

  test('重新登录同一个账号，用途不变，旧的登录信息不会写回去', () async {
    final old = await addMain(
      _account(1, type: {AccountType.main, AccountType.video}),
    );
    final added = _account(1, accessKey: 'new-key');
    await Accounts.addLogin(added);

    expect(Accounts.main, same(added));
    expect(Accounts.video, same(added));
    expect(Accounts.heartbeat.isLogin, isFalse);
    expect(added.type, {AccountType.main, AccountType.video});

    // 旧账号还没结束的请求回来了
    await old.onChange();
    expect(Accounts.account.get('1')!.accessKey, 'new-key');
    expect(
      Accounts.account.get('1')!.type,
      {AccountType.main, AccountType.video},
    );
  });

  group('自动续期', () {
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final soon = now + Duration.secondsPerDay;

    void answerNewTokens() => server.answers[Api.refreshToken] = () => {
      'code': 0,
      'data': {
        'status': 0,
        'token_info': {
          'access_token': 'new-key',
          'refresh_token': 'new-refresh',
          'expires_in': 180 * Duration.secondsPerDay,
        },
        'cookie_info': {
          'cookies': [
            {'name': 'SESSDATA', 'value': 'new-sess'},
            {'name': 'bili_jct', 'value': 'new-csrf'},
          ],
        },
      },
    };

    void expectOld(LoginAccount account) {
      expect(account.accessKey, 'old-key');
      expect(account.refresh, 'old-refresh');
      expect(account.csrf, 'old-csrf');
      expect(account.expiresIn, soon);
    }

    void expectNew(LoginAccount account) {
      expect(account.accessKey, 'new-key');
      expect(account.refresh, 'new-refresh');
      expect(account.csrf, 'new-csrf');
      expect(_cookie(account, 'SESSDATA'), 'new-sess');
      expect(account.expiresIn, greaterThan(soon));
      expect(account.grpcHeaders['authorization'], 'identify_v1 new-key');
    }

    test('续期后马上用新的登录信息，不用重启', () async {
      final account = _account(2, expiresIn: soon);
      await account.onChange();
      // 续期前已经用过旧的
      expect(account.csrf, 'old-csrf');
      expect(account.grpcHeaders['authorization'], 'identify_v1 old-key');

      answerNewTokens();
      server.answers[Api.confirmRefresh] = () => const {'code': 0};
      await account.refreshTokenIfNeeded();
      expectNew(account);
      expect(Accounts.account.get('2')!.accessKey, 'new-key');
    });

    test('确认时用旧的登录信息，带自己的 cookie，不带主账号的', () async {
      await addMain(_account(1, type: {AccountType.main}));
      final account = _account(2, expiresIn: soon);
      await account.onChange();
      answerNewTokens();
      server.answers[Api.confirmRefresh] = () => const {'code': 0};
      await account.refreshTokenIfNeeded();

      final confirm = server.of(Api.confirmRefresh).single;
      expect(confirm.queryParameters['access_key'], 'old-key');
      expect(confirm.queryParameters['refresh_token'], 'old-refresh');
      expect(confirm.queryParameters['session'], 'new-sess');
      final cookie = confirm.headers[HttpHeaders.cookieHeader] as String;
      expect(cookie, contains('DedeUserID=2'));
      expect(cookie, isNot(contains('DedeUserID=1')));
    });

    test('服务器拒绝时继续用旧的', () async {
      final account = _account(2, expiresIn: soon);
      await account.onChange();
      answerNewTokens();
      server.answers[Api.confirmRefresh] = () => const {'code': -400};
      await account.refreshTokenIfNeeded();
      expectOld(account);
    });

    test('确认时断网，保留新的', () async {
      final account = _account(2, expiresIn: soon);
      await account.onChange();
      answerNewTokens();
      // 第一次其实已经生效了，再发一次会被拒绝
      server.answers[Api.confirmRefresh] = () =>
          server.of(Api.confirmRefresh).length == 1
          ? throw const SocketException('断网')
          : const {'code': -400};
      await account.refreshTokenIfNeeded();
      expect(server.of(Api.confirmRefresh), hasLength(1));
      expectNew(account);
    });

    test('离到期还远，或用 cookie 登录的，不发请求', () async {
      await _account(
        2,
        expiresIn: now + 30 * Duration.secondsPerDay,
      ).refreshTokenIfNeeded();
      await _account(3, accessKey: null).refreshTokenIfNeeded();
      expect(server.requests, isEmpty);
    });
  });
}
