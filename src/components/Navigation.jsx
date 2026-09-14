import { NavLink, Link } from 'react-router-dom';
import { BookOpen, Home, Library, Settings, FileText, Sun, Moon } from 'lucide-react';
import { useApp } from '../contexts/AppContext';

export default function Navigation() {
    const { state, actions } = useApp();

    // Determine the current visual theme (resolving 'system' to actual current mode)
    const isDark = state.settings?.theme === 'dark' ||
        (state.settings?.theme === 'system' && window.matchMedia('(prefers-color-scheme: dark)').matches);

    const toggleTheme = () => {
        actions.setSettings({
            theme: isDark ? 'light' : 'dark'
        });
    };

    return (
        <header className="nav-header">
            <Link to="/" className="nav-brand">
                <div className="nav-brand-icon">
                    <BookOpen size={20} />
                </div>
                <span className="nav-brand-text">ScholarLens</span>
            </Link>

            <nav className="nav-links">
                <NavLink to="/" end className={({ isActive }) => `nav-link ${isActive ? 'active' : ''}`}>
                    <Home size={18} />
                    <span>Home</span>
                </NavLink>
                <NavLink to="/library" className={({ isActive }) => `nav-link ${isActive ? 'active' : ''}`}>
                    <Library size={18} />
                    <span>Library</span>
                </NavLink>
                <NavLink to="/reader" className={({ isActive }) => `nav-link ${isActive ? 'active' : ''}`}>
                    <FileText size={18} />
                    <span>Reader</span>
                </NavLink>
                <NavLink to="/settings" className={({ isActive }) => `nav-link ${isActive ? 'active' : ''}`}>
                    <Settings size={18} />
                    <span>Settings</span>
                </NavLink>
            </nav>

            <div className="nav-actions">
                <button
                    onClick={toggleTheme}
                    className="btn btn-ghost btn-icon"
                    title={isDark ? "Switch to Light Mode" : "Switch to Dark Mode"}
                >
                    {isDark ? <Sun size={18} /> : <Moon size={18} />}
                </button>
            </div>
        </header>
    );
}
