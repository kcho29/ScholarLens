/**
 * ContextRail - Right sidebar with Marginalia and Project Chat tabs
 */
import { MessageSquare, BookMarked } from 'lucide-react';
import { useApp } from '../../contexts/AppContext';
import SpoilerToggle from './SpoilerToggle';
import MarginaliaTab from './MarginaliaTab';
import ProjectChatTab from './ProjectChatTab';

export default function ContextRail() {
    const { state, actions } = useApp();

    return (
        <div className="flex flex-col h-full">
            {/* Spoiler Toggle */}
            <SpoilerToggle />

            {/* Tabs */}
            <div className="tabs">
                <button
                    className={`tab ${state.activeTab === 'marginalia' ? 'active' : ''}`}
                    onClick={() => actions.setActiveTab('marginalia')}
                >
                    <BookMarked size={14} className="inline mr-1.5" />
                    Marginalia
                </button>
                <button
                    className={`tab ${state.activeTab === 'project' ? 'active' : ''}`}
                    onClick={() => actions.setActiveTab('project')}
                >
                    <MessageSquare size={14} className="inline mr-1.5" />
                    Project Chat
                </button>
            </div>

            {/* Tab Content */}
            <div className="flex-1 overflow-hidden">
                {state.activeTab === 'marginalia' ? (
                    <MarginaliaTab />
                ) : (
                    <ProjectChatTab />
                )}
            </div>
        </div>
    );
}
