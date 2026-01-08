/**
 * WorkspaceLayout - Main 3-panel layout container
 */
import { useApp } from '../../contexts/AppContext';
import FileExplorer from '../Sidebar/FileExplorer';
import PDFReader from '../PDFViewer/PDFReader';
import ContextRail from '../ContextRail/ContextRail';

export default function WorkspaceLayout() {
    const { state } = useApp();

    if (state.isLoading) {
        return (
            <div className="flex items-center justify-center h-screen w-screen bg-gray-100">
                <div className="flex flex-col items-center gap-4">
                    <div className="loading-spinner" />
                    <p className="text-gray-500 text-sm">Loading ScholarLens...</p>
                </div>
            </div>
        );
    }

    return (
        <div className="workspace-layout">
            {/* Left Sidebar - File Explorer */}
            <aside className="sidebar">
                <FileExplorer />
            </aside>

            {/* Main Stage - PDF Reader */}
            <main className="main-stage">
                <PDFReader />
            </main>

            {/* Right Context Rail - Chat Interface */}
            <aside className="context-rail">
                <ContextRail />
            </aside>
        </div>
    );
}
