import SwiftUI
import UniformTypeIdentifiers
import AppKit

struct ContentView: View {
    @State private var isInspectorVisible = false
    @State private var isImporterPresented = false
    @State private var files: [URL] = []
    @State private var selectedFile: URL? = nil
    
    var body: some View {
        NavigationSplitView {
            SidebarView(files: $files, selectedFile: $selectedFile)
        } detail: {
            ImageViewerView(selectedFile: selectedFile)
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Button(action: { isInspectorVisible.toggle() }) {
                            Label("Info", systemImage: "info.circle")
                                .help("Show or hide metadata/info panel")
                        }
                    }
                    ToolbarItem(placement: .automatic) {
                        Button(action: { isImporterPresented = true }) {
                            Label("Open", systemImage: "folder")
                                .help("Open a folder to browse images and RAW files")
                        }
                    }
                }
                .inspector(isPresented: $isInspectorVisible) {
                    MetadataInspectorView(selectedFile: selectedFile)
                }
                .fileImporter(isPresented: $isImporterPresented, allowedContentTypes: [.folder], allowsMultipleSelection: false) { result in
                    switch result {
                    case .success(let urls):
                        guard let folderURL = urls.first else { return }
                        print("Selected folder: \(folderURL.path)")
                        if folderURL.startAccessingSecurityScopedResource() {
                            do {
                                let resourceKeys: [URLResourceKey] = [.isDirectoryKey]
                                let fileManager = FileManager.default
                                let directoryEnumerator = fileManager.enumerator(at: folderURL, includingPropertiesForKeys: resourceKeys)
                                if directoryEnumerator == nil {
                                    print("directoryEnumerator is nil for: \(folderURL.path)")
                                }
                                var rawFiles: [URL] = []
                                while let file = directoryEnumerator?.nextObject() as? URL {
                                    do {
                                        let resourceValues = try file.resourceValues(forKeys: Set(resourceKeys))
                                        if resourceValues.isDirectory == false {
                                            let ext = file.pathExtension.lowercased()
                                            print("Found file: \(file.path) (ext: \(ext))")
                                            if ["nef", "cr2", "arw", "dng", "rw2", "raf", "orf", "pef", "jpg", "jpeg", "png", "heic", "tif", "tiff", "bmp", "gif"].contains(ext) {
                                                rawFiles.append(file)
                                                print("Added: \(file.lastPathComponent)")
                                            }
                                        }
                                    } catch {
                                        print("Failed to get resource values for: \(file.path) -- Error: \(error)")
                                    }
                                }
                                files = rawFiles.sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
                                print("Total added files: \(files.count)")
                                if !files.contains(where: { $0 == selectedFile }) {
                                    selectedFile = files.first
                                }
                            } catch {
                                // Handle error if needed
                            }
                            folderURL.stopAccessingSecurityScopedResource()
                        } else {
                            print("Failed to start accessing security-scoped resource for: \(folderURL.path)")
                        }
                    case .failure:
                        break
                    }
                }
        }
    }
}

struct SidebarView: View {
    @Binding var files: [URL]
    @Binding var selectedFile: URL?
    
    var body: some View {
        List(selection: $selectedFile) {
            ForEach(files, id: \.self) { file in
                Text(file.lastPathComponent)
                    .tag(file)
            }
        }
        .navigationTitle("Files")
    }
}

struct ImageViewerView: View {
    var selectedFile: URL?
    
    var body: some View {
        if let file = selectedFile {
            VStack {
                Rectangle()
                    .fill(Color.gray.opacity(0.3))
                    .frame(width: 400, height: 300)
                    .overlay(Text(file.lastPathComponent).font(.headline))
                Text("Image preview here")
                    .foregroundStyle(.secondary)
            }
        } else {
            Text("Select a file to view")
                .foregroundStyle(.secondary)
        }
    }
}

struct MetadataInspectorView: View {
    var selectedFile: URL?
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let file = selectedFile {
                Text("Metadata for \(file.lastPathComponent)")
                    .font(.headline)
                Divider()
                Text("Camera: —")
                Text("Lens: —")
                Text("Shutter: —")
                Text("ISO: —")
                Text("GPS: —")
            } else {
                Text("No file selected")
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding()
        .frame(minWidth: 200)
    }
}
