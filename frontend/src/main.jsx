import { createRoot } from 'react-dom/client'
import { useState, useRef, useEffect } from 'react'
import {
  UserRound,
  Store,
  Package,
  ShoppingCart,
  Heart,
  Search,
  Truck,
  LayoutGrid,
  X,
  ChevronRight,
} from 'lucide-react'
import { Market, api, useMarket, useLoad, go, Heading, Loading, Empty } from './shared'
import { Account, Auth } from './Account'
import { Catalog, Product } from './Catalog'
import { Cart } from './Cart'
import { Tracking, OrderList, Order } from './Orders'
import { Seller } from './Seller'
import '@fontsource-variable/manrope'
import './style.css'
import './mobile.css'

function Logo() {
  return (
    <a href="#/" className="brand" aria-label="Полка — на главную">
      <i>
        <b />
        <b />
        <b />
      </i>
      Полка
    </a>
  )
}
function NavItem({ Icon, label, to, count, action, active }) {
  const content = (
    <>
      <span>
        <Icon strokeWidth={1.85} />
        {count > 0 && <b>{count}</b>}
      </span>
      {label}
    </>
  )
  return action ? (
    <button className="navItem" aria-label={label} onClick={action}>
      {content}
    </button>
  ) : (
    <a aria-label={label} href={'#/' + to} className={'navItem ' + (active ? 'active' : '')}>
      {content}
    </a>
  )
}
function Header({ page, param }) {
  const { me, cart, categories, favorites, openAuth } = useMarket()
  const [query, setQuery] = useState('')
  const [menu, setMenu] = useState(false)
  const menuRef = useRef(null)
  useEffect(() => {
    setQuery(page === 'search' ? param : '')
    setMenu(false)
  }, [page, param])
  useEffect(() => {
    function outside(e) {
      if (!menuRef.current?.contains(e.target)) setMenu(false)
    }
    function escape(e) {
      if (e.key === 'Escape') setMenu(false)
    }
    document.addEventListener('pointerdown', outside)
    document.addEventListener('keydown', escape)
    return () => {
      document.removeEventListener('pointerdown', outside)
      document.removeEventListener('keydown', escape)
    }
  }, [])
  const popular = [
    'Электроника',
    'Смартфоны',
    'Обувь',
    'Дом',
    'Красота',
    'Спорт',
    'Аксессуары',
    'Ноутбуки',
  ]
  const links = popular.map((name) => categories.find((c) => c.name === name)).filter(Boolean)
  return (
    <header>
      <div className="wrap">
        <div className="top">
          <Logo />
          <div className="catalogMenu" ref={menuRef}>
            <button className="primary" aria-expanded={menu} onClick={() => setMenu(!menu)}>
              {menu ? <X size={19} /> : <LayoutGrid size={19} />}Каталог
            </button>
            {menu && (
              <div className="dropdown" onClick={() => setMenu(false)}>
                <a href="#/">
                  Все товары
                  <ChevronRight size={17} />
                </a>
                {categories
                  .filter((c) => !c.parent_id)
                  .map((c) => (
                    <div key={c.id}>
                      <a href={'#/category/' + c.id}>{c.name}</a>
                      {categories
                        .filter((sub) => sub.parent_id === c.id)
                        .map((sub) => (
                          <a className="sub" key={sub.id} href={'#/category/' + sub.id}>
                            {sub.name}
                          </a>
                        ))}
                    </div>
                  ))}
              </div>
            )}
          </div>
          <form
            className="search"
            onSubmit={(e) => {
              e.preventDefault()
              go(query.trim() ? '/search/' + encodeURIComponent(query.trim()) : '/')
            }}
          >
            <input
              type="search"
              aria-label="Поиск товаров"
              value={query}
              onChange={(e) => setQuery(e.target.value)}
              placeholder="Найти на Полке"
              maxLength={120}
            />
            <button aria-label="Найти">
              <Search size={21} />
            </button>
          </form>
          <nav className="actions">
            <NavItem
              Icon={UserRound}
              label={me ? 'Профиль' : 'Войти'}
              to="account"
              active={page === 'account'}
              action={!me ? () => openAuth() : null}
            />
            <NavItem Icon={Package} label="Заказы" to="orders" active={page === 'orders'} />
            <NavItem
              Icon={Heart}
              label="Избранное"
              to="favorites"
              count={favorites.length}
              active={page === 'favorites'}
            />
            <NavItem
              Icon={ShoppingCart}
              label="Корзина"
              to="cart"
              count={cart.reduce((n, i) => n + i.quantity, 0)}
              active={page === 'cart'}
            />
          </nav>
        </div>
        <div className="subnav">
          <nav>
            {links.map((c) => (
              <a
                key={c.id}
                className={page === 'category' && Number(param) === c.id ? 'active' : ''}
                href={'#/category/' + c.id}
              >
                {c.name}
              </a>
            ))}
          </nav>
          <div>
            <a href="#/track">
              <Truck size={17} />
              Отследить заказ
            </a>
            <a href="#/seller">
              <Store size={16} />
              {me?.seller_id ? 'Мой магазин' : 'Стать продавцом'}
            </a>
          </div>
        </div>
      </div>
    </header>
  )
}
function LoginModal({ after, close }) {
  const ref = useRef()
  useEffect(() => {
    ref.current.showModal()
    return () => ref.current?.close()
  }, [])
  return (
    <dialog
      ref={ref}
      onCancel={close}
      onClick={(e) => {
        if (e.target === ref.current) close()
      }}
    >
      <div className="modalInner">
        <button className="icon close" onClick={close} aria-label="Закрыть">
          <X size={20} />
        </button>
        <Auth after={after} />
      </div>
    </dialog>
  )
}
function Page({ page, param, mode }) {
  const { me } = useMarket()
  if (['', 'category', 'search', 'favorites'].includes(page))
    return <Catalog page={page} param={param} />
  if (page === 'product') return <Product id={Number(param)} />
  if (page === 'track') return <Tracking number={param} />
  if (!me)
    return (
      <div className="panel loginPage">
        <Auth />
      </div>
    )
  if (page === 'account') return <Account />
  if (page === 'cart') return <Cart />
  if (page === 'seller') return <Seller tab={param} />
  if (page === 'orders')
    return (
      <>
        <Heading>Мои заказы</Heading>
        <OrderList />
      </>
    )
  if (page === 'admin' && me.role === 'admin')
    return (
      <>
        <Heading back="/account">Все заказы</Heading>
        <OrderList mode="admin" />
      </>
    )
  if (page === 'order') return <Order id={Number(param)} mode={mode || 'buyer'} />
  return <Empty title="Страница не найдена" />
}

function App() {
  const [hash, setHash] = useState(location.hash)
  const [page, raw = '', mode] = hash.replace(/^#\/?/, '').split('/')
  let param = raw
  try {
    param = decodeURIComponent(raw)
  } catch {}
  const [me, setMe] = useState(null)
  const [ready, setReady] = useState(!sessionStorage.getItem('polka.token'))
  const [cart, setCart] = useState([])
  const [cartBusy, setCartBusy] = useState(false)
  const [favorites, setFavorites] = useState(() =>
    JSON.parse(localStorage.getItem('polka.favorites') || '[]'),
  )
  const [auth, setAuth] = useState(null)
  const [toast, setToast] = useState('')
  const categories = useLoad('/categories')
  const timer = useRef()
  function notify(text) {
    clearTimeout(timer.current)
    setToast(text)
    timer.current = setTimeout(() => setToast(''), 3200)
  }
  const refreshMe = async () => setMe(await api('/me'))
  const refreshCart = async () => setCart(await api('/cart'))
  async function loadUser() {
    const [user, items] = await Promise.all([api('/me'), api('/cart')])
    setMe(user)
    setCart(items)
    return items
  }
  function clearUser() {
    setMe(null)
    setCart([])
    sessionStorage.removeItem('polka.token')
    setAuth(null)
  }
  useEffect(() => {
    function navigate() {
      setHash(location.hash)
      setToast('')
      setAuth(null)
      window.scrollTo(0, 0)
    }
    function expired() {
      clearUser()
      notify('Сеанс истёк. Войдите заново.')
    }
    window.addEventListener('hashchange', navigate)
    window.addEventListener('session-expired', expired)
    if (sessionStorage.getItem('polka.token'))
      loadUser()
        .catch((e) => notify(e.message))
        .finally(() => setReady(true))
    return () => {
      window.removeEventListener('hashchange', navigate)
      window.removeEventListener('session-expired', expired)
    }
  }, [])
  useEffect(() => {
    if (me && page === 'cart') refreshCart().catch((e) => notify(e.message))
  }, [page, me?.id])
  async function login(token, after) {
    sessionStorage.setItem('polka.token', token)
    const items = await loadUser()
    setAuth(null)
    if (after) {
      const existing = items.find((i) => i.product_id === after)
      if (!existing) await changeCart(after, 1, true)
    }
  }
  async function logout() {
    try {
      await api('/auth/session', 'DELETE')
    } catch (e) {
      notify(e.message)
    }
    clearUser()
    go('/')
  }
  function toggleFavorite(id) {
    const next = favorites.includes(id) ? favorites.filter((n) => n !== id) : [...favorites, id]
    localStorage.setItem('polka.favorites', JSON.stringify(next))
    setFavorites(next)
  }
  async function changeCart(id, quantity, justLoggedIn = false) {
    if (!me && !justLoggedIn) {
      setAuth({ after: id })
      return
    }
    setCartBusy(true)
    try {
      await api('/cart/items/' + id, quantity ? 'PUT' : 'DELETE', quantity ? { quantity } : undefined)
      await refreshCart()
      if (quantity === 1 && page !== 'cart') notify('Товар в корзине')
    } catch (e) {
      notify(e.message)
    } finally {
      setCartBusy(false)
    }
  }
  const ctx = {
    me,
    login,
    logout,
    openAuth: () => setAuth({}),
    refreshMe,
    cart,
    refreshCart,
    cartBusy,
    changeCart,
    favorites,
    toggleFavorite,
    categories: categories.data || [],
  }
  return (
    <Market.Provider value={ctx}>
      <Header page={page} param={param} />
      <main className="wrap" key={hash + ':' + (me?.id || 0)}>
        {ready ? <Page page={page} param={param} mode={mode} /> : <Loading />}
      </main>
      <footer>
        <div className="wrap">
          <Logo />
          <a href="#/track">Отследить заказ</a>
          <a href="#/seller">Кабинет продавца</a>
        </div>
      </footer>
      {auth && <LoginModal after={auth.after} close={() => setAuth(null)} />}
      {toast && (
        <div className="toast" role="status">
          {toast}
        </div>
      )}
    </Market.Provider>
  )
}

createRoot(document.getElementById('root')).render(<App />)
