/**
 * ContextRail - Right sidebar with Marginalia, Project Chat, and Tutor tabs
 */
import { MessageSquare, BookMarked, GraduationCap } from 'lucide-react';
import { useApp } from '../../contexts/AppContext';
import SpoilerToggle from './SpoilerToggle';
import MarginaliaTab from './MarginaliaTab';
import ProjectChatTab from './ProjectChatTab';
import TutorTab from './TutorTab';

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
                    Project
                </button>
                <button
                    className={`tab ${state.activeTab === 'tutor' ? 'active' : ''}`}
                    onClick={() => actions.setActiveTab('tutor')}
                >
                    <GraduationCap size={14} className="inline mr-1.5" />
                    Tutor
                </button>
            </div>

            {/* Tab Content */}
            <div className="flex-1 overflow-hidden">
                {state.activeTab === 'marginalia' ? (
                    <MarginaliaTab />
                ) : state.activeTab === 'tutor' ? (
                    <TutorTab />
                ) : (
                    <ProjectChatTab />
                )}
            </div>
        </div>
    );
}

