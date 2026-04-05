import * as Y from 'yjs'
import { Awareness, applyAwarenessUpdate, encodeAwarenessUpdate } from 'y-protocols/awareness'

interface CableSubscription {
  perform: (action: string, data?: Record<string, unknown>) => void
  unsubscribe: () => void
}

interface Cable {
  subscriptions: {
    create: (
      params: Record<string, unknown>,
      callbacks: {
        connected?: () => void
        disconnected?: () => void
        received?: (data: unknown) => void
      }
    ) => CableSubscription
  }
}

export class ActionCableProvider {
  doc: Y.Doc
  awareness: Awareness
  documentId: number
  private cable: Cable
  private subscription: CableSubscription | null = null
  private synced = false
  private connected = false
  private clientId: string
  private getContentJson: (() => string) | null = null
  private onSync: (() => void) | null = null
  private onConnect: (() => void) | null = null
  private onDisconnect: (() => void) | null = null
  private pendingUpdates: Uint8Array[] = []

  private _boundOnDocUpdate: (update: Uint8Array, origin: unknown) => void
  private _boundOnAwarenessUpdate: () => void

  constructor(doc: Y.Doc, cable: Cable, documentId: number, options?: {
    getContentJson?: () => string
    onSync?: () => void
    onConnect?: () => void
    onDisconnect?: () => void
  }) {
    this.doc = doc
    this.awareness = new Awareness(doc)
    this.documentId = documentId
    this.cable = cable
    this.clientId = Math.random().toString(36).substring(2, 15)
    this.getContentJson = options?.getContentJson || null
    this.onSync = options?.onSync || null
    this.onConnect = options?.onConnect || null
    this.onDisconnect = options?.onDisconnect || null

    this._boundOnDocUpdate = this.onDocUpdate.bind(this)
    this._boundOnAwarenessUpdate = this.onAwarenessUpdate.bind(this)

    this.doc.on('update', this._boundOnDocUpdate)
    this.awareness.on('update', this._boundOnAwarenessUpdate)
    this.connect()
  }

  private connect() {
    this.subscription = this.cable.subscriptions.create(
      { channel: 'DocumentChannel', document_id: this.documentId },
      {
        connected: () => {
          console.log('[ActionCableProvider] Connected to document', this.documentId)
          this.connected = true
          this.flushPendingUpdates()
          this.onConnect?.()
        },
        disconnected: () => {
          console.log('[ActionCableProvider] Disconnected')
          this.synced = false
          this.connected = false
          this.onDisconnect?.()
        },
        received: (data: unknown) => {
          this.onReceive(data as Record<string, unknown>)
        }
      }
    )
  }

  private onReceive(data: Record<string, unknown>) {
    const type = data.type as string

    switch (type) {
      case 'sync_step1': {
        // Initial full document sync from server
        const encoded = data.data as string
        if (encoded && encoded.length > 0) {
          const update = base64ToUint8Array(encoded)
          console.log('[ActionCableProvider] sync_step1: applying', update.length, 'bytes')
          Y.applyUpdate(this.doc, update, 'remote')
          const frag = this.doc.getXmlFragment('default')
          console.log('[ActionCableProvider] After sync_step1: XmlFragment length=', frag.length, 'content=', JSON.stringify(frag.toJSON()))
        }
        this.synced = true
        console.log('[ActionCableProvider] Initial sync complete')
        this.onSync?.()
        break
      }
      case 'sync_update': {
        // Incremental update from another client
        const origin = data.origin as string
        if (origin !== this.clientId) {
          const update = base64ToUint8Array(data.data as string)
          Y.applyUpdate(this.doc, update, 'remote')
        }
        break
      }
      case 'awareness': {
        if (data.client_id !== this.clientId) {
          const update = base64ToUint8Array(data.data as string)
          applyAwarenessUpdate(this.awareness, update, 'remote')
        }
        break
      }
    }
  }

  private onDocUpdate(update: Uint8Array, origin: unknown) {
    if (origin === 'remote') return

    if (!this.subscription || !this.connected) {
      console.log('[ActionCableProvider] Queuing update (not connected yet), size:', update.byteLength)
      this.pendingUpdates.push(update)
      return
    }

    this.sendUpdate(update)
  }

  private sendUpdate(update: Uint8Array) {
    if (!this.subscription) return

    const encoded = uint8ArrayToBase64(update)
    console.log('[ActionCableProvider] Sending sync_update to server, encoded length:', encoded.length)
    const payload: Record<string, unknown> = {
      type: 'sync_update',
      data: encoded,
      client_id: this.clientId
    }
    if (this.getContentJson) {
      payload.content_json = this.getContentJson()
    }
    this.subscription.perform('receive', payload)
  }

  private flushPendingUpdates() {
    if (this.pendingUpdates.length === 0) return

    console.log('[ActionCableProvider] Flushing', this.pendingUpdates.length, 'pending updates')
    const merged = Y.mergeUpdates(this.pendingUpdates)
    this.pendingUpdates = []
    this.sendUpdate(merged)
  }

  private onAwarenessUpdate() {
    if (!this.subscription || !this.connected) return

    const update = encodeAwarenessUpdate(this.awareness, [this.doc.clientID])
    this.subscription.perform('receive', {
      type: 'awareness',
      data: uint8ArrayToBase64(update)
    })
  }

  destroy() {
    this.doc.off('update', this._boundOnDocUpdate)
    this.awareness.off('update', this._boundOnAwarenessUpdate)
    if (this.subscription) {
      this.subscription.unsubscribe()
      this.subscription = null
    }
    this.awareness.destroy()
  }
}

function uint8ArrayToBase64(bytes: Uint8Array): string {
  let binary = ''
  for (let i = 0; i < bytes.byteLength; i++) {
    binary += String.fromCharCode(bytes[i])
  }
  return btoa(binary)
}

function base64ToUint8Array(base64: string): Uint8Array {
  const binary = atob(base64)
  const bytes = new Uint8Array(binary.length)
  for (let i = 0; i < binary.length; i++) {
    bytes[i] = binary.charCodeAt(i)
  }
  return bytes
}
