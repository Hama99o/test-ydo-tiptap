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
                  <v-list-item v-if="documents.length === 0" title="No documents yet" />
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
                <v-btn color="primary" @click="createDocument" :disabled="!newDocTitle">
                  Create
                </v-btn>
              </v-card-actions>
            </v-card>
          </v-col>
        </v-row>

        <template v-else>
          <v-btn variant="text" @click="selectedDocument = null" class="mb-2" prepend-icon="mdi-arrow-left">
            Back to documents
          </v-btn>
          <CollaborativeEditor :document-id="selectedDocument" />
        </template>
      </v-container>
    </v-main>
  </v-app>
</template>

<script setup lang="ts">
import { ref, onMounted } from 'vue'
import CollaborativeEditor from './components/CollaborativeEditor.vue'

interface DocumentItem {
  id: number
  title: string
}

const documents = ref<DocumentItem[]>([])
const selectedDocument = ref<number | null>(null)
const newDocTitle = ref('')

async function fetchDocuments() {
  const res = await fetch('/api/documents')
  documents.value = await res.json()
}

async function createDocument() {
  const res = await fetch('/api/documents', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ title: newDocTitle.value })
  })
  if (res.ok) {
    newDocTitle.value = ''
    await fetchDocuments()
  }
}

function selectDocument(id: number) {
  selectedDocument.value = id
}

onMounted(fetchDocuments)
</script>
