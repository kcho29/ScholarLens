/**
 * Reader Rail - Chat sidebar with tabs
 */
import { MessageSquare, BookMarked, FileText, GraduationCap } from 'lucide-react';
import { useApp } from '../../contexts/AppContext';
import MarginaliaTab from '../ContextRail/MarginaliaTab';
import DocumentChatTab from '../ContextRail/DocumentChatTab';
import ProjectChatTab from '../ContextRail/ProjectChatTab';
import TutorTab from '../ContextRail/TutorTab';

export default function ReaderRail() {
    const { state, actions } = useApp();

    return (
        <aside className="reader-rail">
            <div className="chat-tabs">
                <button
                    className={`chat-tab ${state.activeTab === 'marginalia' ? 'active' : ''}`}
                    onClick={() => actions.setActiveTab('marginalia')}
                >
                    <BookMarked size={14} style={{ display: 'inline', marginRight: '0.375rem', verticalAlign: '-2px' }} />
                    Marginalia
                </button>
                <button
                    className={`chat-tab ${state.activeTab === 'document' ? 'active' : ''}`}
                    onClick={() => actions.setActiveTab('document')}
                >
                    <FileText size={14} style={{ display: 'inline', marginRight: '0.375rem', verticalAlign: '-2px' }} />
                    Document
                </button>
                <button
                    className={`chat-tab ${state.activeTab === 'project' ? 'active' : ''}`}
                    onClick={() => actions.setActiveTab('project')}
                >
                    <MessageSquare size={14} style={{ display: 'inline', marginRight: '0.375rem', verticalAlign: '-2px' }} />
                    Project
                </button>
                <button
                    className={`chat-tab ${state.activeTab === 'tutor' ? 'active' : ''}`}
                    onClick={() => actions.setActiveTab('tutor')}
                >
                    <GraduationCap size={14} style={{ display: 'inline', marginRight: '0.375rem', verticalAlign: '-2px' }} />
                    Tutor
                </button>
            </div>

            <div style={{ flex: 1, overflow: 'hidden', display: 'flex', flexDirection: 'column' }}>
                {state.activeTab === 'marginalia' ? (
                    <MarginaliaTab />
                ) : state.activeTab === 'document' ? (
                    <DocumentChatTab />
                ) : state.activeTab === 'tutor' ? (
                    <TutorTab />
                ) : (
                    <ProjectChatTab />
                )}
            </div>
        </aside>
    );
}

