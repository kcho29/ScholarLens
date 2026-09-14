import React from 'react';

export default class ReaderErrorBoundary extends React.Component {
    constructor(props) {
        super(props);
        this.state = { hasError: false, error: null, errorInfo: null };
    }

    static getDerivedStateFromError(error) {
        return { hasError: true, error };
    }

    componentDidCatch(error, errorInfo) {
        this.setState({ errorInfo });
        console.error("Reader Error Boundary Caught:", error, errorInfo);
        try {
            fetch('http://localhost:9999', {
                method: 'POST',
                body: error.toString() + "\n\n" + errorInfo.componentStack
            }).catch(console.error);
        } catch (e) { }
    }

    render() {
        if (this.state.hasError) {
            return (
                <div style={{ padding: '2rem', color: 'red', background: 'white', position: 'absolute', inset: 0, zIndex: 9999, overflow: 'auto' }}>
                    <h2>Reader Crashed!</h2>
                    <pre style={{ whiteSpace: 'pre-wrap', fontFamily: 'monospace' }}>{this.state.error && this.state.error.toString()}</pre>
                    <pre style={{ whiteSpace: 'pre-wrap', fontFamily: 'monospace' }}>{this.state.errorInfo && this.state.errorInfo.componentStack}</pre>
                </div>
            );
        }
        return this.props.children;
    }
}
