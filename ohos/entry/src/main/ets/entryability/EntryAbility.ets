
import { FlutterAbility, FlutterEngine } from '@ohos/flutter_ohos';
import { GeneratedPluginRegistrant } from '../plugins/GeneratedPluginRegistrant';
import { ReeloAvPlayerPlugin } from '../plugins/ReeloAvPlayerPlugin';
import { ReeloClipboardPlugin } from '../plugins/ReeloClipboardPlugin';
import { ReeloDevicePlugin } from '../plugins/ReeloDevicePlugin';
import { ReeloStoragePlugin } from '../plugins/ReeloStoragePlugin';

export default class EntryAbility extends FlutterAbility {
  configureFlutterEngine(flutterEngine: FlutterEngine) {
    super.configureFlutterEngine(flutterEngine)
    GeneratedPluginRegistrant.registerWith(flutterEngine)
    flutterEngine.getPlugins()?.add(new ReeloDevicePlugin())
    flutterEngine.getPlugins()?.add(new ReeloStoragePlugin())
    flutterEngine.getPlugins()?.add(new ReeloClipboardPlugin())
    flutterEngine.getPlugins()?.add(new ReeloAvPlayerPlugin())
  }
}
