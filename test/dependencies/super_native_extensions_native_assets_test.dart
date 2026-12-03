@TestOn('vm')
library;

import 'dart:ffi';

import 'package:flutter_test/flutter_test.dart';

@Native<Int64 Function(Pointer<Void>)>(
  assetId: 'package:super_native_extensions/super_native_extensions_native',
  symbol: 'super_native_extensions_init_message_channel_context',
)
external int _initializeMessageChannel(Pointer<Void> data);

void main() {
  test(
    'the native asset loads and exports the message channel initializer',
    () {
      // Resolve the real library without creating a native context in Flutter Tester.
      final address =
          Native.addressOf<NativeFunction<Int64 Function(Pointer<Void>)>>(
            _initializeMessageChannel,
          );
      expect(address.address, isNonZero);
    },
  );
}
