/**
 * Navigation Header - App-wide navigation component
 */
import { NavLink, Link } from 'react-router-dom';
import { BookOpen, Home, Library, Settings, FileText } from 'lucide-react';

export default function Navigation() {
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
                {/* Placeholder for future actions */}
            </div>
        </header>
    );
}
