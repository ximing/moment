import { asset } from '@kit.AssetStoreKit'
import { util } from '@kit.ArkTS'
import { BusinessError } from '@kit.BasicServicesKit'
import { clearVaultValue, readVaultValue, SecretSlot, TextCodec, writeVaultValue } from './VaultCodec'

const SESSION_ALIAS: string = 'moment.session.v1'
const ASSET_STATUS_MISMATCH: number = 24000005

function errorCode(e: BusinessError): number {
  return typeof e.code === 'number' ? e.code : 0
}

function failure(action: string, e: BusinessError): Error {
  const code = errorCode(e)
  if (code === ASSET_STATUS_MISMATCH) {
    return new Error(action + '，请解锁后重试')
  }
  if (code) {
    return new Error(action + '（错误码 ' + String(code) + '），请稍后重试')
  }
  return new Error(action + '，请稍后重试')
}

class Utf8Codec implements TextCodec {
  encode(text: string): Uint8Array {
    return new util.TextEncoder().encodeInto(text)
  }

  decode(bytes: Uint8Array): string {
    return util.TextDecoder.create('utf-8').decodeToString(bytes)
  }
}

class AssetSlot implements SecretSlot {
  private codec: TextCodec

  constructor(codec: TextCodec) {
    this.codec = codec
  }

  private query(alias: string): asset.AssetMap {
    const map: asset.AssetMap = new Map()
    map.set(asset.Tag.ALIAS, this.codec.encode(alias))
    return map
  }

  private addWithPolicy(alias: string, value: Uint8Array, accessibility: asset.Accessibility): void {
    const map = this.query(alias)
    map.set(asset.Tag.SECRET, value)
    map.set(asset.Tag.ACCESSIBILITY, accessibility)
    map.set(asset.Tag.CONFLICT_RESOLUTION, asset.ConflictResolution.OVERWRITE)
    asset.addSync(map)
  }

  get(alias: string): Uint8Array | null {
    const map = this.query(alias)
    map.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL)
    try {
      const found = asset.querySync(map)
      if (!found.length) return null
      return found[0].get(asset.Tag.SECRET) as Uint8Array
    } catch (e) {
      const err = e as BusinessError
      if (errorCode(err) === asset.ErrorCode.NOT_FOUND) return null
      throw failure('暂时无法读取登录信息', err)
    }
  }

  put(alias: string, value: Uint8Array): void {
    try {
      this.addWithPolicy(alias, value, asset.Accessibility.DEVICE_FIRST_UNLOCKED)
    } catch (e) {
      const err = e as BusinessError
      if (errorCode(err) === ASSET_STATUS_MISMATCH) {
        try {
          this.addWithPolicy(alias, value, asset.Accessibility.DEVICE_POWERED_ON)
          return
        } catch (fallbackError) {
          throw failure('未能安全保存登录信息', fallbackError as BusinessError)
        }
      }
      throw failure('未能安全保存登录信息', err)
    }
  }

  remove(alias: string): void {
    try {
      asset.removeSync(this.query(alias))
    } catch (e) {
      const err = e as BusinessError
      if (errorCode(err) !== asset.ErrorCode.NOT_FOUND) {
        throw failure('未能清除登录信息', err)
      }
    }
  }
}

export class SecureStore {
  private codec: TextCodec = new Utf8Codec()
  private slot: SecretSlot = new AssetSlot(this.codec)

  read(): string {
    return readVaultValue(this.slot, this.codec, SESSION_ALIAS)
  }

  write(token: string): void {
    writeVaultValue(this.slot, this.codec, SESSION_ALIAS, token)
  }

  clear(): void {
    clearVaultValue(this.slot, this.codec, SESSION_ALIAS)
  }
}
