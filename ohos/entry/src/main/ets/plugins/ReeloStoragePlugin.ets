import common from '@ohos.app.ability.common';
import preferences from '@ohos.data.preferences';
import {
  FlutterPlugin,
  FlutterPluginBinding,
  MethodCall,
  MethodCallHandler,
  MethodChannel,
  MethodResult
} from '@ohos/flutter_ohos';

const CHANNEL_NAME: string = 'reelo.storage';
const STORE_NAME: string = 'reelo_local_state';
const STATE_KEY: string = 'library_state_v1';

// Preferences caches instances by store name across engine attachments.
let writeTail: Promise<void> = Promise.resolve();
let needsReload: boolean = false;
let reload: Promise<void> | null = null;

export class ReeloStoragePlugin implements FlutterPlugin, MethodCallHandler {
  private channel: MethodChannel | null = null;
  private applicationContext: common.Context | null = null;

  getUniqueClassName(): string {
    return 'ReeloStoragePlugin';
  }

  onAttachedToEngine(binding: FlutterPluginBinding): void {
    this.applicationContext = binding.getApplicationContext();
    this.channel = new MethodChannel(binding.getBinaryMessenger(), CHANNEL_NAME);
    this.channel.setMethodCallHandler(this);
  }

  onDetachedFromEngine(_binding: FlutterPluginBinding): void {
    this.channel?.setMethodCallHandler(null);
    this.channel = null;
    this.applicationContext = null;
  }

  onMethodCall(call: MethodCall, result: MethodResult): void {
    this.dispatchAsync(call, result);
  }

  private async getStore(): Promise<preferences.Preferences> {
    const context = this.applicationContext;
    if (context === null) {
      throw new Error('ReeloStoragePlugin is not attached to a FlutterEngine');
    }
    if (needsReload) {
      if (reload === null) {
        reload = preferences.removePreferencesFromCache(context, STORE_NAME)
          .then(() => { needsReload = false; })
          .finally(() => { reload = null; });
      }
      await reload;
    }
    return preferences.getPreferences(context, STORE_NAME);
  }

  private async save(state: string): Promise<void> {
    const store = await this.getStore();
    try {
      await store.put(STATE_KEY, state);
      await store.flush();
    } catch (error) {
      // A failed flush can leave an uncommitted value visible to the next engine.
      needsReload = true;
      throw new Error(String(error));
    }
  }

  private async dispatchAsync(call: MethodCall, result: MethodResult): Promise<void> {
    try {
      if (call.method === 'readState') {
        // A read that overlaps a new write may have seen its tentative value.
        // Allow a fresh read even if a previous read has stalled.
        while (true) {
          const pending = writeTail;
          await pending;
          const store = await this.getStore();
          const state = await store.get(STATE_KEY, '') as string;
          if (pending === writeTail) {
            result.success(state);
            return;
          }
        }
      }
      if (call.method === 'writeState') {
        const state: string = call.args as string;
        if (typeof state !== 'string') {
          result.error('invalid_state', 'State must be a JSON string', null);
          return;
        }
        const write = writeTail.then(() => this.save(state));
        writeTail = write.catch(() => {});
        await write;
        result.success(null);
        return;
      }
      result.notImplemented();
    } catch (error) {
      result.error('storage_error', String(error), null);
    }
  }
}
