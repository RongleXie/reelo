import pasteboard from '@ohos.pasteboard';
import common from '@ohos.app.ability.common';
import PlatformView, { Params } from '@ohos/flutter_ohos/src/main/ets/plugin/platform/PlatformView';
import {
  FlutterPlugin,
  FlutterPluginBinding,
  BinaryMessenger,
  MethodChannel,
  PlatformViewFactory,
  StandardMessageCodec,
  Any
} from '@ohos/flutter_ohos';

const CHANNEL_NAME = 'reelo.transfer';
const VIEW_TYPE = 'reelo.secure_paste_button';
const TRANSFER_PREFIX = 'Reelo1.';
const MAX_TRANSFER_LENGTH = 512 * 1024;

@Builder
function buildSecurePasteButton(params: Params) {
  PasteButton({
    icon: PasteIconStyle.LINES,
    text: PasteDescription.PASTE
  }).onClick((_event, authorization) => {
    (params.platformView as ReeloSecurePasteView).beginPaste(authorization);
  });
}

class ReeloSecurePasteView extends PlatformView {
  private readonly channel: MethodChannel;
  private requestId: number = 0;

  constructor(channel: MethodChannel) {
    super();
    this.channel = channel;
  }

  getView(): WrappedBuilder<[Params]> {
    return wrapBuilder(buildSecurePasteButton);
  }

  async beginPaste(authorization: PasteButtonOnClickResult): Promise<void> {
    const requestId = ++this.requestId;
    this.channel.invokeMethod('pasteRequested', requestId);
    if (authorization !== PasteButtonOnClickResult.SUCCESS) {
      this.channel.invokeMethod('pasteDenied', requestId);
      return;
    }

    try {
      const data = await pasteboard.getSystemPasteboard().getData();
      if (requestId !== this.requestId) return;
      const code = (data.getPrimaryText() ?? '').trim();
      if (code.length === 0) {
        this.channel.invokeMethod('pasteEmpty', requestId);
        return;
      }
      if (code.length > MAX_TRANSFER_LENGTH) {
        this.channel.invokeMethod('pasteOversized', requestId);
        return;
      }
      if (!code.startsWith(TRANSFER_PREFIX)) {
        this.channel.invokeMethod('pasteInvalid', requestId);
        return;
      }
      this.channel.invokeMethod('pasteCode', [requestId, code]);
    } catch (_error) {
      if (requestId === this.requestId) {
        this.channel.invokeMethod('pasteFailed', requestId);
      }
    }
  }

  dispose(): void {
    this.requestId++;
  }
}

class ReeloSecurePasteButtonFactory extends PlatformViewFactory {
  private readonly messenger: BinaryMessenger;

  constructor(messenger: BinaryMessenger) {
    super(StandardMessageCodec.INSTANCE);
    this.messenger = messenger;
  }

  create(_context: common.Context, viewId: number, _args: Any): PlatformView {
    return new ReeloSecurePasteView(new MethodChannel(this.messenger, CHANNEL_NAME + '/' + viewId));
  }
}

export class ReeloClipboardPlugin implements FlutterPlugin {
  getUniqueClassName(): string {
    return 'ReeloClipboardPlugin';
  }

  onAttachedToEngine(binding: FlutterPluginBinding): void {
    binding.getPlatformViewRegistry().registerViewFactory(
      VIEW_TYPE,
      new ReeloSecurePasteButtonFactory(binding.getBinaryMessenger())
    );
  }

  onDetachedFromEngine(_binding: FlutterPluginBinding): void {
  }
}
