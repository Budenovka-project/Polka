import { createContext, useContext, useEffect, useState } from 'react'
import { Box, Check, ChevronLeft, Copy, LoaderCircle, Minus, Plus, ShoppingCart } from 'lucide-react'

export const Market = createContext(null)
export const useMarket = () => useContext(Market)
export const money = (n) => new Intl.NumberFormat('ru-RU', { maximumFractionDigits: 2 }).format(n) + ' ₽'
export const date = (d) =>
  new Date(d).toLocaleString('ru-RU', {
    day: 'numeric',
    month: 'short',
    hour: '2-digit',
    minute: '2-digit',
  })
export const go = (path) => {
  location.hash = path
}
export const formData = (event) => Object.fromEntries(new FormData(event.currentTarget))
export const statuses = {
  created: 'Оформлен',
  assembling: 'На сборке',
  handed_over: 'Передан в доставку',
  in_transit: 'В пути',
  delivered: 'Доставлен',
  cancelled: 'Отменён',
}

export async function api(path, method = 'GET', data) {
  const headers = {}
  const token = sessionStorage.getItem('polka.token')
  if (token) headers.Authorization = 'Bearer ' + token
  if (data) headers['Content-Type'] = 'application/json'
  const res = await fetch('/api' + path, {
    method,
    headers,
    body: data ? JSON.stringify(data) : undefined,
  }).catch(() => {
    throw Error('Нет связи с сервером. Повторите попытку.')
  })
  if (res.status === 204) return null
  const result = await res.json().catch(() => null)
  if (!res.ok) {
    if (
      res.status === 401 &&
      token &&
      sessionStorage.getItem('polka.token') === token &&
      path !== '/auth/login'
    ) {
      sessionStorage.removeItem('polka.token')
      window.dispatchEvent(new Event('session-expired'))
    }
    let message = result?.detail
    if (Array.isArray(message)) {
      const fields = message[0]?.loc || []
      if (fields.includes('email')) message = 'Проверьте адрес электронной почты'
      else if (fields.includes('phone')) message = 'Введите от 10 до 15 цифр в номере телефона'
      else if (fields.includes('point_id')) message = 'Выберите адрес доставки из списка'
      else message = 'Проверьте заполнение полей'
    }
    if (res.status === 404 && path.startsWith('/track/'))
      message = 'Заказ с таким трек-номером не найден'
    throw Error(typeof message === 'string' ? message : 'Сервис временно недоступен')
  }
  return result
}

export async function list(path) {
  const all = []
  while (true) {
    const rows = await api(path + (path.includes('?') ? '&' : '?') + 'limit=100&offset=' + all.length)
    all.push(...rows)
    if (rows.length < 100) return all
  }
}

export function useLoad(path, { many = false, poll = 0 } = {}) {
  const [revision, setRevision] = useState(0)
  const [state, setState] = useState({})
  useEffect(() => {
    if (!path) return
    let active = true,
      timer
    async function load() {
      try {
        const data = await (many ? list(path) : api(path))
        if (active) setState({ path, data })
      } catch (e) {
        if (active) setState({ path, error: e.message })
      }
      if (active && poll) timer = setTimeout(load, poll)
    }
    load()
    return () => {
      active = false
      clearTimeout(timer)
    }
  }, [path, revision, many, poll])
  const { data, error } = path && state.path === path ? state : {}
  return { data, error, refresh: () => setRevision((n) => n + 1) }
}

export function useAction() {
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const run = async (fn) => {
    if (busy) return
    setBusy(true)
    setError('')
    try {
      await fn()
    } catch (e) {
      setError(e.message)
    } finally {
      setBusy(false)
    }
  }
  return { busy, error, run }
}

export function ErrorBox({ message }) {
  return message ? (
    <p role="alert" className="error">
      {message}
    </p>
  ) : null
}
export function Loading({ resource }) {
  if (resource?.error)
    return (
      <div className="empty">
        <ErrorBox message={resource.error} />
        <button className="soft" onClick={resource.refresh}>
          Повторить
        </button>
      </div>
    )
  return (
    <div className="empty" role="status">
      <LoaderCircle className="spin" /> Загрузка…
    </div>
  )
}
export function Empty({ title, children }) {
  return (
    <div className="empty panel">
      <Box size={40} strokeWidth={1.5} />
      <h2>{title}</h2>
      {children || (
        <a href="#/" className="primary">
          В каталог
        </a>
      )}
    </div>
  )
}
export function Heading({ children, back = '/', action }) {
  return (
    <div className="heading">
      <a href={'#' + back} aria-label="Назад" className="icon">
        <ChevronLeft />
      </a>
      <h1>{children}</h1>
      {action}
    </div>
  )
}
export function Photo({ product }) {
  const [failed, setFailed] = useState('')
  const src = product?.attributes?.image_url
  if (!src || typeof src !== 'string' || !/^(https:\/\/|\/images\/[\w.-]+$)/.test(src) || failed === src)
    return <Box size={52} strokeWidth={1.3} color="#9baac1" />
  return (
    <img src={src} alt={product.title} onError={() => setFailed(src)} referrerPolicy="no-referrer" />
  )
}
export function NumberControl({ item }) {
  const { changeCart, cartBusy } = useMarket()
  return (
    <div className="counter">
      <button
        disabled={cartBusy}
        onClick={() => changeCart(item.product_id, item.quantity - 1)}
        aria-label="Уменьшить"
      >
        <Minus size={17} />
      </button>
      {item.quantity}
      <button
        disabled={cartBusy || item.quantity >= Math.min(item.available, 999)}
        onClick={() => changeCart(item.product_id, item.quantity + 1)}
        aria-label="Увеличить"
      >
        <Plus size={17} />
      </button>
    </div>
  )
}
export function Buy({ product, compact = false }) {
  const { me, cart, changeCart, cartBusy } = useMarket()
  if (me?.seller_id === product.seller_id)
    return (
      <a className="soft" href="#/seller">
        Мой товар
      </a>
    )
  const item = cart.find((i) => i.product_id === product.id)
  if (item) return <NumberControl item={item} />
  return (
    <button
      className={'primary buy ' + (compact ? 'compact' : '')}
      disabled={!product.quantity || cartBusy}
      onClick={() => changeCart(product.id, 1)}
      aria-label={'В корзину — ' + product.title}
    >
      <ShoppingCart size={19} />
      {product.quantity ? 'В корзину' : 'Распродано'}
    </button>
  )
}
export function TrackCode({ value }) {
  const [copied, setCopied] = useState(false)
  return (
    <div className="trackcode">
      <span>{value}</span>
      <button
        title="Скопировать трек-номер"
        onClick={async () => {
          try {
            await navigator.clipboard.writeText(value)
            setCopied(true)
            setTimeout(() => setCopied(false), 2000)
          } catch {
            window.prompt('Трек-номер', value)
          }
        }}
      >
        {copied ? <Check size={18} /> : <Copy size={18} />}
      </button>
    </div>
  )
}
