/**
 * FileExplorer - Left sidebar with drag-and-drop PDF upload
 */
import { useState, useCallback } from 'react';
import { FileText, Upload, Trash2, Settings, FolderOpen } from 'lucide-react';
import { useApp } from '../../contexts/AppContext';
import SettingsModal from './SettingsModal';

export default function FileExplorer() {
    const { state, actions } = useApp();
    const [isDragging, setIsDragging] = useState(false);
    const [isSettingsOpen, setIsSettingsOpen] = useState(false);

    const handleDragOver = useCallback((e) => {
        e.preventDefault();
        e.stopPropagation();
        setIsDragging(true);
    }, []);

    const handleDragLeave = useCallback((e) => {
        e.preventDefault();
        e.stopPropagation();
        setIsDragging(false);
    }, []);

    const handleDrop = useCallback(async (e) => {
        e.preventDefault();
        e.stopPropagation();
        setIsDragging(false);

        const files = Array.from(e.dataTransfer.files);
        const pdfFiles = files.filter(file => file.type === 'application/pdf');

        for (const file of pdfFiles) {
            await actions.addPDF(file);
        }
    }, [actions]);

    const handleFileSelect = useCallback(async (e) => {
        const files = Array.from(e.target.files);
        for (const file of files) {
            if (file.type === 'application/pdf') {
                await actions.addPDF(file);
            }
        }
        e.target.value = ''; // Reset input
    }, [actions]);

    const pdfList = Object.values(state.pdfs).sort((a, b) => b.uploadedAt - a.uploadedAt);

    return (
        <div className="flex flex-col h-full">
            {/* Header */}
            <div className="p-4 border-b border-gray-200">
                <h1 className="text-lg font-semibold text-gray-900 flex items-center gap-2">
                    <FolderOpen size={20} className="text-blue-500" />
                    ScholarLens
                </h1>
                <p className="text-xs text-gray-500 mt-1">Academic PDF Reader</p>
            </div>

            {/* Drop Zone */}
            <div className="p-3">
                <label
                    className={`drop-zone ${isDragging ? 'active' : ''}`}
                    onDragOver={handleDragOver}
                    onDragLeave={handleDragLeave}
                    onDrop={handleDrop}
                >
                    <input
                        type="file"
                        accept="application/pdf"
                        multiple
                        onChange={handleFileSelect}
                        className="hidden"
                    />
                    <Upload size={24} className="text-gray-400 mx-auto mb-2" />
                    <p className="text-sm text-gray-600">
                        Drop PDFs here or <span className="text-blue-500">browse</span>
                    </p>
                </label>
            </div>

            {/* File List */}
            <div className="flex-1 overflow-y-auto px-2">
                {pdfList.length === 0 ? (
                    <div className="text-center text-gray-400 text-sm py-8">
                        No documents yet
                    </div>
                ) : (
                    <div className="space-y-1">
                        {pdfList.map((pdf) => (
                            <div
                                key={pdf.id}
                                className={`file-item group ${state.activePdfId === pdf.id ? 'active' : ''}`}
                                onClick={() => actions.setActivePDF(pdf.id)}
                            >
                                <FileText size={16} className="flex-shrink-0" />
                                <span className="flex-1 truncate text-sm">{pdf.name}</span>
                                <button
                                    onClick={(e) => {
                                        e.stopPropagation();
                                        actions.removePDF(pdf.id);
                                    }}
                                    className="opacity-0 group-hover:opacity-100 p-1 hover:bg-red-100 rounded transition-opacity"
                                    title="Delete"
                                >
                                    <Trash2 size={14} className="text-red-500" />
                                </button>
                            </div>
                        ))}
                    </div>
                )}
            </div>

            {/* Settings */}
            <div className="settings-section">
                <button
                    className="settings-btn"
                    onClick={() => setIsSettingsOpen(true)}
                >
                    <Settings size={16} />
                    <span>LLM Settings</span>
                </button>
            </div>

            {/* Settings Modal */}
            {isSettingsOpen && (
                <SettingsModal onClose={() => setIsSettingsOpen(false)} />
            )}
        </div>
    );
}
