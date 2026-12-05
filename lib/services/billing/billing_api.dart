import 'dart:async';

/// One HTTP answer from a billing function.
class BillingHttpResponse {
  final int status;
  final String body;
  final Map<String, String> headers;
  const BillingHttpResponse(this.status, this.body, [this.headers = const {}]);
}

/// The request never got an answer: [kind] is 'offline' (no connection) or 'timeout' (sent, no answer in time).
class BillingNetworkError implements Exception {
  final String kind;
  const BillingNetworkError(this.kind);
  @override
  String toString() => 'BillingNetworkError($kind)';
}

/// Everything the billing service needs from the outside world, so tests can replace it.
abstract class BillingApi {
  /// A user RPC (billing_summary, billing_history, billing_exchange, billing_buy_pass, billing_set_auto_exchange).
  Future<dynamic> rpc(String fn, {Map<String, dynamic>? params});

  /// POST billing-checkout with the attempt's idempotency key. Throws [BillingNetworkError] when there is no answer.
  Future<BillingHttpResponse> postCheckout(Map<String, dynamic> body, {required String idempotencyKey});

  /// GET billing-checkout?purchase=<id>. Throws [BillingNetworkError] when there is no answer.
  Future<BillingHttpResponse> getStatus(String purchaseId);

  /// Sends the billing-return request the payment page was redirected to (without following its redirect).
  Future<void> touchReturn(Uri url);

  /// The payment host the in-app page may load.
  String get functionsHost;

  /// The signed-in user (pending purchases are kept per user), or null.
  String? get userId;

  /// This install's id (first top-up bonus is once per device too).
  Future<String?> deviceId();
}

/// This offline build has no plans or payments: everything is BYOK and already unlocked. Any call that would have
/// reached Telesia's billing server says it is offline, so no screen waits and nothing leaves the phone.
class LocalBillingApi implements BillingApi {
  @override
  String get functionsHost => 'localhost';

  @override
  String? get userId => 'local';

  @override
  Future<String?> deviceId() async => null;

  @override
  Future<dynamic> rpc(String fn, {Map<String, dynamic>? params}) async => throw const BillingNetworkError('offline');

  @override
  Future<BillingHttpResponse> postCheckout(Map<String, dynamic> body, {required String idempotencyKey}) async =>
      throw const BillingNetworkError('offline');

  @override
  Future<BillingHttpResponse> getStatus(String purchaseId) async => throw const BillingNetworkError('offline');

  @override
  Future<void> touchReturn(Uri url) async {}
}
