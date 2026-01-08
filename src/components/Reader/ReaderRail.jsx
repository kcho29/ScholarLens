/**
 * Reader Rail - Chat sidebar with tabs
 */
import { MessageSquare, BookMarked } from 'lucide-react';
import { useApp } from '../../contexts/AppContext';
import SpoilerToggle from '../ContextRail/SpoilerToggle';
import MarginaliaTab from '../ContextRail/MarginaliaTab';
import ProjectChatTab from '../ContextRail/ProjectChatTab';

export default function ReaderRail() {
    const { state, actions } = useApp();

    return (
        <aside className="reader-rail">
            <SpoilerToggle />

            <div className="chat-tabs">
                <button
                    className={`chat-tab ${state.activeTab === 'marginalia' ? 'active' : ''}`}
                    onClick={() => actions.setActiveTab('marginalia')}
                >
                    <BookMarked size={14} style={{ display: 'inline', marginRight: '0.375rem', verticalAlign: '-2px' }} />
                    Marginalia
                </button>
                <button
                    className={`chat-tab ${state.activeTab === 'project' ? 'active' : ''}`}
                    onClick={() => actions.setActiveTab('project')}
                >
                    <MessageSquare size={14} style={{ display: 'inline', marginRight: '0.375rem', verticalAlign: '-2px' }} />
                    Project Chat
                </button>
            </div>

            <div style={{ flex: 1, overflow: 'hidden', display: 'flex', flexDirection: 'column' }}>
                {state.activeTab === 'marginalia' ? (
                    <MarginaliaTab />
                ) : (
                    <ProjectChatTab />
                )}
            </div>
        </aside>
    );
}
