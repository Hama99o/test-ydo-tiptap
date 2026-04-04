<template>
  <v-card>
    <v-card-title class="d-flex align-center">
      <span>Document #{{ documentId }}</span>
      <v-spacer />
      <v-chip
        :color="connected ? 'success' : 'error'"
        size="small"
        class="ml-2"
      >
        {{ connected ? 'Connected' : 'Disconnected' }}
      </v-chip>
      <v-chip
        v-for="user in collaborators"
        :key="user.clientId"
        :color="user.color"
        size="small"
        class="ml-1"
      >
        {{ user.name }}
      </v-chip>
    </v-card-title>

    <v-divider />

    <v-card-text class="editor-wrapper">
      <div v-if="editor" class="toolbar mb-2">
        <v-btn-group density="compact" variant="outlined">
          <v-btn
            @click="editor!.chain().focus().toggleBold().run()"
            :active="editor!.isActive('bold')"
            icon="mdi-format-bold"
            size="small"
          />
          <v-btn
            @click="editor!.chain().focus().toggleItalic().run()"
            :active="editor!.isActive('italic')"
            icon="mdi-format-italic"
            size="small"
          />
          <v-btn
            @click="editor!.chain().focus().toggleStrike().run()"
            :active="editor!.isActive('strike')"
            icon="mdi-format-strikethrough"
            size="small"
          />
          <v-btn
            @click="editor!.chain().focus().toggleBulletList().run()"
            :active="editor!.isActive('bulletList')"
            icon="mdi-format-list-bulleted"
            size="small"
          />
          <v-btn
            @click="editor!.chain().focus().toggleOrderedList().run()"
            :active="editor!.isActive('orderedList')"
            icon="mdi-format-list-numbered"
            size="small"
          />
          <v-btn
            @click="editor!.chain().focus().toggleHeading({ level: 2 }).run()"
            :active="editor!.isActive('heading', { level: 2 })"
            icon="mdi-format-header-2"
            size="small"
          />
          <v-btn
            @click="editor!.chain().focus().toggleBlockquote().run()"
            :active="editor!.isActive('blockquote')"
            icon="mdi-format-quote-close"
            size="small"
          />
        </v-btn-group>
      </div>

      <editor-content :editor="editor" class="tiptap-editor" />
    </v-card-text>

    <v-divider />

    <v-card-text>
      <v-expansion-panels variant="accordion">
        <v-expansion-panel title="Debug: Tiptap JSON">
          <v-expansion-panel-text>
            <pre class="text-caption">{{ editorJson }}</pre>
          </v-expansion-panel-text>
        </v-expansion-panel>
      </v-expansion-panels>
    </v-card-text>
  </v-card>
</template>

<script setup lang="ts">
import { ref, onMounted, onBeforeUnmount, computed } from 'vue'
import { Editor, EditorContent } from '@tiptap/vue-3'
import StarterKit from '@tiptap/starter-kit'
import Collaboration from '@tiptap/extension-collaboration'
import CollaborationCursor from '@tiptap/extension-collaboration-cursor'
import * as Y from 'yjs'
import { ActionCableProvider } from '@/composables/ActionCableProvider'

import { createConsumer } from '@rails/actioncable'

const props = defineProps<{
  documentId: number
}>()

const editor = ref<Editor | null>(null)
const connected = ref(false)
const editorJson = computed(() => {
  if (!editor.value) return '{}'
  return JSON.stringify(editor.value.getJSON(), null, 2)
})

const collaborators = ref<Array<{ clientId: number; name: string; color: string }>>([])

const COLORS = ['#958DF1', '#F98181', '#FBBC88', '#FAF594', '#70CFF8', '#94FADB', '#B9F18D']
const NAMES = ['Alice', 'Bob', 'Carol', 'Dave', 'Eve', 'Frank', 'Grace']

let ydoc: Y.Doc | null = null
let provider: ActionCableProvider | null = null

function getRandomName() {
  return NAMES[Math.floor(Math.random() * NAMES.length)]
}

function getRandomColor() {
  return COLORS[Math.floor(Math.random() * COLORS.length)]
}

onMounted(() => {
  ydoc = new Y.Doc()

  // Create ActionCable consumer
  const wsUrl = `${window.location.protocol === 'https:' ? 'wss:' : 'ws:'}//${window.location.host}/cable`
  const cable = createConsumer(wsUrl)

  provider = new ActionCableProvider(ydoc, cable as any, props.documentId)
  connected.value = true

  const userName = getRandomName()
  const userColor = getRandomColor()

  // Set awareness local state
  provider.awareness.setLocalStateField('user', {
    name: userName,
    color: userColor
  })

  // Track collaborators
  provider.awareness.on('change', () => {
    const states = provider!.awareness.getStates()
    const users: Array<{ clientId: number; name: string; color: string }> = []
    states.forEach((state, clientId) => {
      if (clientId !== ydoc!.clientID && state.user) {
        users.push({
          clientId,
          name: state.user.name,
          color: state.user.color
        })
      }
    })
    collaborators.value = users
  })

  editor.value = new Editor({
    extensions: [
      StarterKit.configure({
        history: false // Handled by Yjs
      }),
      Collaboration.configure({
        document: ydoc
      }),
      CollaborationCursor.configure({
        provider: provider as any
      })
    ]
  })
})

onBeforeUnmount(() => {
  editor.value?.destroy()
  provider?.destroy()
  ydoc?.destroy()
})
</script>

<style>
.tiptap-editor .tiptap {
  border: 1px solid #ccc;
  border-radius: 4px;
  padding: 16px;
  min-height: 300px;
  outline: none;
}

.tiptap-editor .tiptap:focus {
  border-color: #1976d2;
}

/* Collaboration cursor styles */
.collaboration-cursor__caret {
  border-left: 1px solid #0d0d0d;
  border-right: 1px solid #0d0d0d;
  margin-left: -1px;
  margin-right: -1px;
  pointer-events: none;
  position: relative;
  word-break: normal;
}

.collaboration-cursor__label {
  border-radius: 3px 3px 3px 0;
  color: #fff;
  font-size: 12px;
  font-style: normal;
  font-weight: 600;
  left: -1px;
  line-height: normal;
  padding: 0.1rem 0.3rem;
  position: absolute;
  top: -1.4em;
  user-select: none;
  white-space: nowrap;
}
</style>
