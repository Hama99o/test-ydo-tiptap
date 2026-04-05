<template>
  <v-app>
    <v-app-bar color="primary" density="compact">
      <v-app-bar-title>Tiptap Collaborative Editor</v-app-bar-title>
    </v-app-bar>

    <v-main>
      <v-container fluid class="pa-4">
        <v-row v-if="!selectedDocument">
          <v-col cols="12" md="6">
            <v-card>
              <v-card-title>Documents</v-card-title>
              <v-card-text>
                <v-list>
                  <v-list-item
                    v-for="doc in documents"
                    :key="doc.id"
                    @click="selectDocument(doc.id)"
                    :title="doc.title"
                    :subtitle="`ID: ${doc.id}`"
                    prepend-icon="mdi-file-document"
                  />
                  <v-list-item
                    v-if="documents.length === 0"
                    title="No documents yet"
                  />
                </v-list>
              </v-card-text>
              <v-card-actions>
                <v-text-field
                  v-model="newDocTitle"
                  label="New document title"
                  density="compact"
                  hide-details
                  class="mr-2"
                />
                <v-btn
                  color="primary"
                  @click="createDocument"
                  :disabled="!newDocTitle"
                >
                  Create
                </v-btn>
              </v-card-actions>
            </v-card>
          </v-col>
        </v-row>

        <template v-else>
          <v-btn
            variant="text"
            @click="goBack"
            class="mb-2"
            prepend-icon="mdi-arrow-left"
          >
            Back to documents
          </v-btn>

          <v-card v-if="loadingDocument" class="mb-4">
            <v-card-text class="text-center">
              <v-progress-circular indeterminate />
            </v-card-text>
          </v-card>

          <template v-else-if="currentDocument">
            <v-card class="mb-4">
              <v-card-title>{{ currentDocument.title }}</v-card-title>
              <v-card-subtitle>
                Created:
                {{ new Date(currentDocument.created_at).toLocaleString() }} —
                Updated:
                {{ new Date(currentDocument.updated_at).toLocaleString() }}
              </v-card-subtitle>

              <v-card-text>
                <v-expansion-panels variant="accordion">
                  <v-expansion-panel title="Saved content_json">
                    <v-expansion-panel-text>
                      <pre class="text-caption">{{ formattedContentJson }}</pre>
                    </v-expansion-panel-text>
                  </v-expansion-panel>
                </v-expansion-panels>
              </v-card-text>
            </v-card>

            <CollaborativeEditor :document-id="selectedDocument!" />
          </template>
        </template>
      </v-container>
    </v-main>
  </v-app>
</template>

<script setup lang="ts">
import { ref, onMounted, computed } from "vue";
import CollaborativeEditor from "./components/CollaborativeEditor.vue";

interface DocumentItem {
  id: number;
  title: string;
}

interface DocumentDetail {
  id: number;
  title: string;
  content_json: string | null;
  ydoc_binary: string | null;
  created_at: string;
  updated_at: string;
}

const documents = ref<DocumentItem[]>([]);
const selectedDocument = ref<number | null>(null);
const currentDocument = ref<DocumentDetail | null>(null);
const loadingDocument = ref(false);
const newDocTitle = ref("");

const formattedContentJson = computed(() => {
  if (!currentDocument.value?.content_json) return "null";
  try {
    return JSON.stringify(
      JSON.parse(currentDocument.value.content_json),
      null,
      2,
    );
  } catch {
    return currentDocument.value.content_json;
  }
});

async function fetchDocuments() {
  const res = await fetch("/api/documents");
  documents.value = await res.json();
}

async function createDocument() {
  const res = await fetch("/api/documents", {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ title: newDocTitle.value }),
  });
  if (res.ok) {
    newDocTitle.value = "";
    await fetchDocuments();
  }
}

function selectDocument(id: number) {
  selectedDocument.value = id;
  fetchDocument(id);
}

async function fetchDocument(id: number) {
  loadingDocument.value = true;
  try {
    const res = await fetch(`/api/documents/${id}`);
    currentDocument.value = await res.json();
  } finally {
    loadingDocument.value = false;
  }
}

function goBack() {
  selectedDocument.value = null;
  currentDocument.value = null;
}

onMounted(fetchDocuments);
</script>
