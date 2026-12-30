import 'dart:io';

import 'package:mqtt_client/mqtt_client.dart';

import 'mqtt_ipv6_connections.dart';

/// Signature for resolving IPv6 addresses for [host].
typedef Ipv6Lookup = Future<List<InternetAddress>> Function(String host);

/// Exception thrown internally/to callers when [connectWithIpv6Fallback] is
/// cancelled via `isCancelled` before completing.
class FallbackCancelledException implements Exception {
  const FallbackCancelledException();

  @override
  String toString() => 'FallbackCancelledException: Connection attempt cancelled.';
}

/// Result returned by [connectWithIpv6Fallback].
class Ipv6FallbackResult<T> {
  const Ipv6FallbackResult({
    required this.value,
    required this.usedIpv6Fallback,
  });

  /// The connected resource returned by `connectDefault` or `connectResolved`.
  final T value;

  /// True when the connection succeeded via an explicit IPv6 fallback lookup.
  final bool usedIpv6Fallback;
}

/// Default predicate deciding whether [error] warrants an explicit IPv6 lookup.
bool shouldAttemptIpv6Fallback(Object error) {
  return error is SocketException || error is NoConnectionException;
}

/// Default IPv6 DNS lookup using `dart:io`.
Future<List<InternetAddress>> defaultIpv6Lookup(String host) {
  return InternetAddress.lookup(host, type: InternetAddressType.IPv6);
}

/// Connects via [connectDefault] first and, on lookup/reachability failures for
/// non-literal hostnames, resolves IPv6 addresses and tries each candidate via
/// [connectResolved] while preserving the original hostname for TLS/WebSocket.
///
/// If [isCancelled] returns `true` between attempts (or during lookup), throws
/// [FallbackCancelledException]. Callers are responsible for cleaning up the
/// returned value if cancellation occurred while an attempt was in flight.
Future<Ipv6FallbackResult<T>> connectWithIpv6Fallback<T>({
  required String host,
  required Future<T> Function(NormalizedBrokerHost normalized) connectDefault,
  required Future<T> Function(InternetAddress target, String originalHost)
      connectResolved,
  Ipv6Lookup? lookupIpv6,
  bool Function(Object error)? shouldFallback,
  bool Function()? isCancelled,
  void Function(String message)? onLog,
}) async {
  final normalized = normalizeBrokerHost(host);
  final lookup = lookupIpv6 ?? defaultIpv6Lookup;
  final checkFallback = shouldFallback ?? shouldAttemptIpv6Fallback;

  void ensureNotCancelled() {
    if (isCancelled?.call() ?? false) {
      throw const FallbackCancelledException();
    }
  }

  Object primaryError;
  StackTrace primaryStack;
  try {
    final value = await connectDefault(normalized);
    return Ipv6FallbackResult<T>(value: value, usedIpv6Fallback: false);
  } catch (error, stackTrace) {
    primaryError = error;
    primaryStack = stackTrace;
    ensureNotCancelled();
  }

  if (normalized.isIpLiteral || !checkFallback(primaryError)) {
    Error.throwWithStackTrace(primaryError, primaryStack);
  }

  onLog?.call(
    'Primary MQTT connection to "${normalized.host}" failed ($primaryError); '
    'attempting IPv6 fallback lookup...',
  );

  List<InternetAddress> ipv6Addresses;
  try {
    final lookedUp = await lookup(normalized.host);
    ipv6Addresses = lookedUp
        .where((addr) => addr.type == InternetAddressType.IPv6)
        .toList(growable: false);
  } catch (error) {
    ensureNotCancelled();
    onLog?.call('IPv6 lookup for "${normalized.host}" failed: $error');
    Error.throwWithStackTrace(primaryError, primaryStack);
  }

  ensureNotCancelled();
  if (ipv6Addresses.isEmpty) {
    onLog?.call('IPv6 lookup for "${normalized.host}" returned no addresses.');
    Error.throwWithStackTrace(primaryError, primaryStack);
  }

  Object lastFallbackError = primaryError;
  StackTrace lastFallbackStack = primaryStack;
  for (final address in ipv6Addresses) {
    ensureNotCancelled();
    onLog?.call(
      'Trying IPv6 fallback ${address.address} for "${normalized.host}"...',
    );
    try {
      final value = await connectResolved(address, normalized.host);
      return Ipv6FallbackResult<T>(value: value, usedIpv6Fallback: true);
    } catch (error, stackTrace) {
      lastFallbackError = error;
      lastFallbackStack = stackTrace;
    }
  }

  ensureNotCancelled();
  Error.throwWithStackTrace(lastFallbackError, lastFallbackStack);
}
