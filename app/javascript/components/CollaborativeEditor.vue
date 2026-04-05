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
        {{ connected ? "Connected" : "Disconnected" }}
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
      <svn-pro-tiptap
        v-if="providerReady"
        ref="svnProTiptapRef"
        :auto-focus="false"
        :with-border="false"
        :collaboration="collaborationConfig"
        class="h-full"
      />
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
import {
  ref,
  shallowRef,
  onMounted,
  onBeforeUnmount,
  computed,
  markRaw,
} from "vue";
import { SvnProTiptap } from "svn-ui-library";
import * as Y from "yjs";
import { ActionCableProvider } from "@/composables/ActionCableProvider";
import { createConsumer } from "@rails/actioncable";

/**
 * y-rb (Ruby) can only store XML element attributes as strings.
 * ProseMirror expects native types (numbers, arrays, null).
 * String "1" for colspan causes `col += "1"` → string concatenation → broken table map.
 * This function walks the Y.Doc XML tree and parses string values back to native types.
 */
function fixYDocAttributeTypes(doc: Y.Doc, field: string) {
  const fragment = doc.getXmlFragment(field);
  if (!fragment || fragment.length === 0) return;

  doc.transact(() => {
    walkAndFixElement(fragment);
  }, "fixAttrs");
}

function walkAndFixElement(parent: Y.XmlFragment | Y.XmlElement) {
  for (let i = 0; i < parent.length; i++) {
    const child = parent.get(i);
    if (child instanceof Y.XmlElement) {
      fixElementAttrs(child);
      walkAndFixElement(child);
    }
  }
}

function fixElementAttrs(element: Y.XmlElement) {
  const attrs = element.getAttributes();
  for (const [key, value] of Object.entries(attrs)) {
    if (typeof value !== "string") continue;

    // Remove empty strings — let ProseMirror use schema defaults (typically null)
    if (value === "") {
      element.removeAttribute(key);
      continue;
    }

    // Parse JSON values: "1" → 1, "[306]" → [306], "null" → null, "true" → true
    try {
      const parsed = JSON.parse(value);
      if (typeof parsed !== "string") {
        element.setAttribute(key, parsed);
      }
    } catch {
      // Not valid JSON (plain text, CSS, URLs) — keep as string
    }
  }
}

const props = defineProps<{
  documentId: number;
}>();

const svnProTiptapRef = ref<InstanceType<typeof SvnProTiptap> | null>(null);
const connected = ref(false);
const providerReady = ref(false);

const editorJson = computed(() => {
  const editor = svnProTiptapRef.value?.editor;
  if (!editor) return "{}";
  return JSON.stringify(editor.getJSON(), null, 2);
});

const collaborators = ref<
  Array<{ clientId: number; name: string; color: string }>
>([]);

const COLORS = [
  "#958DF1",
  "#F98181",
  "#FBBC88",
  "#FAF594",
  "#70CFF8",
  "#94FADB",
  "#B9F18D",
];
const NAMES = ["Alice", "Bob", "Carol", "Dave", "Eve", "Frank", "Grace"];

const ydoc = shallowRef<Y.Doc | null>(null);
const provider = shallowRef<ActionCableProvider | null>(null);

const userName = NAMES[Math.floor(Math.random() * NAMES.length)];
const userColor = COLORS[Math.floor(Math.random() * COLORS.length)];

const collaborationConfig = computed(() => {
  if (!ydoc.value || !provider.value) return undefined;

  return {
    document: ydoc.value,
    field: "default",
    provider: provider.value,
    caret: {
      user: {
        name: userName,
        color: userColor,
      },
    },
  };
});

onMounted(() => {
  const doc = markRaw(new Y.Doc());
  ydoc.value = doc;

  const wsUrl = `${window.location.protocol === "https:" ? "wss:" : "ws:"}//${window.location.host}/cable`;
  const cable = createConsumer(wsUrl);

  const p = markRaw(
    new ActionCableProvider(doc, cable as any, props.documentId, {
      getContentJson: () =>
        JSON.stringify(svnProTiptapRef.value?.editor?.getJSON() ?? {}),
      onSync: () => {
        console.log(
          "[CollaborativeEditor] Sync complete, fixing Y.Doc attribute types",
        );
        fixYDocAttributeTypes(doc, "default");
        console.log("[CollaborativeEditor] Rendering editor");
        providerReady.value = true;
      },
      onConnect: () => {
        connected.value = true;
      },
      onDisconnect: () => {
        connected.value = false;
      },
    }),
  );
  provider.value = p;

  p.awareness.setLocalStateField("user", {
    name: userName,
    color: userColor,
  });

  p.awareness.on("change", () => {
    const states = p.awareness.getStates();
    const users: Array<{ clientId: number; name: string; color: string }> = [];
    states.forEach((state, clientId) => {
      if (clientId !== doc.clientID && state.user) {
        users.push({
          clientId,
          name: state.user.name,
          color: state.user.color,
        });
      }
    });
    collaborators.value = users;
  });
});

onBeforeUnmount(() => {
  provider.value?.destroy();
  ydoc.value?.destroy();
});
</script>

<style>
.editor-wrapper .main-tiptap {
  min-height: 300px;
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
