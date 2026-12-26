import { asset } from '@kit.AssetStoreKit'
import { util } from '@kit.ArkTS'
import { BusinessError } from '@kit.BasicServicesKit'
export class SecureStore {
  private query(): asset.AssetMap {
    const map: asset.AssetMap = new Map()
    map.set(asset.Tag.ALIAS, new util.TextEncoder().encodeInto('moment.session.v1'))
    return map
  }

  read(): string {
    const map = this.query()
    map.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL)
    try {
      const found = asset.querySync(map)
      if (!found.length) return ''
      const bytes = found[0].get(asset.Tag.SECRET) as Uint8Array
      return util.TextDecoder.create('utf-8').decodeToString(bytes)
    } catch (e) {
      if ((e as BusinessError).code === asset.ErrorCode.NOT_FOUND) return ''
      throw new Error('暂时无法读取登录信息，请解锁后重试')
    }
  }

  write(token: string): void {
    const map = this.query()
    map.set(asset.Tag.SECRET, new util.TextEncoder().encodeInto(token))
    map.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_UNLOCKED)
    map.set(asset.Tag.CONFLICT_RESOLUTION, asset.ConflictResolution.OVERWRITE)
    try {
      asset.addSync(map)
    } catch {
      throw new Error('未能安全保存登录信息，请解锁后重试')
    }
  }

  clear(): void {
    try {
      asset.removeSync(this.query())
    } catch (e) {
      if ((e as BusinessError).code !== asset.ErrorCode.NOT_FOUND) throw new Error('未能清除登录信息')
    }
  }
}
