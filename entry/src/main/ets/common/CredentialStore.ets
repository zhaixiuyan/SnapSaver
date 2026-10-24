import { preferences } from '@kit.ArkData';
import { Context } from '@kit.AbilityKit';

const STORE_NAME: string = 'douyin_credentials';
const KEY_UIFID: string = 'uifid_temp';
const KEY_TTWID: string = 'ttwid';
const KEY_AC_NONCE: string = 'ac_nonce';
const KEY_AC_SIGNATURE: string = 'ac_signature';
const KEY_S_V_WEB_ID: string = 's_v_web_id';
const KEY_TIMESTAMP: string = 'obtained_at';

export class VisitorCredential {
  uifid: string = '';
  ttwid: string = '';
  acNonce: string = '';
  acSignature: string = '';
  sVWebId: string = '';
  obtainedAt: number = 0;

  isValid(): boolean {
    return this.uifid.length > 50 && this.ttwid.length > 0;
  }
}

export class CredentialStore {
  static async load(context: Context): Promise<VisitorCredential> {
    const pref = await preferences.getPreferences(context, STORE_NAME);
    const cred = new VisitorCredential();
    cred.uifid = (await pref.get(KEY_UIFID, '')) as string;
    cred.ttwid = (await pref.get(KEY_TTWID, '')) as string;
    cred.acNonce = (await pref.get(KEY_AC_NONCE, '')) as string;
    cred.acSignature = (await pref.get(KEY_AC_SIGNATURE, '')) as string;
    cred.sVWebId = (await pref.get(KEY_S_V_WEB_ID, '')) as string;
    cred.obtainedAt = (await pref.get(KEY_TIMESTAMP, 0)) as number;
    return cred;
  }

  static async save(context: Context, cred: VisitorCredential): Promise<void> {
    const pref = await preferences.getPreferences(context, STORE_NAME);
    await pref.put(KEY_UIFID, cred.uifid);
    await pref.put(KEY_TTWID, cred.ttwid);
    await pref.put(KEY_AC_NONCE, cred.acNonce);
    await pref.put(KEY_AC_SIGNATURE, cred.acSignature);
    await pref.put(KEY_S_V_WEB_ID, cred.sVWebId);
    await pref.put(KEY_TIMESTAMP, cred.obtainedAt);
    await pref.flush();
  }

  static async clear(context: Context): Promise<void> {
    const pref = await preferences.getPreferences(context, STORE_NAME);
    await pref.delete(KEY_UIFID);
    await pref.delete(KEY_TTWID);
    await pref.delete(KEY_AC_NONCE);
    await pref.delete(KEY_AC_SIGNATURE);
    await pref.delete(KEY_S_V_WEB_ID);
    await pref.delete(KEY_TIMESTAMP);
    await pref.flush();
  }
}
